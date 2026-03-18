import 'package:flutter/material.dart';
import 'dart:convert';
import 'package:http/http.dart' as http;
import 'package:ramotrainer/consts.dart';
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
  final MarkingResult? markingResult; // only for result-type messages
  final String? expectedText;         // only for result-type messages

  ChatMessage({
    required this.text,
    required this.type,
    this.markingResult,
    this.expectedText,
  }) : time = DateTime.now();

  bool get isUser           => type == MessageType.user;
  bool get isCoaching       => type == MessageType.coaching;
  bool get isTranslationHint=> type == MessageType.translationHint;
  bool get isResult         => type == MessageType.result;
}

// ── Script parser ─────────────────────────────────────────────────────────
List<ScriptLine> parseScript(String script) {
  final lines = <ScriptLine>[];
  for (final raw in script.split('\n')) {
    final line = raw.trim();
    if (line.startsWith('A:')) lines.add(ScriptLine('A', line.substring(2).trim()));
    else if (line.startsWith('B:')) lines.add(ScriptLine('B', line.substring(2).trim()));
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
        if (p != null) return p.whereType<Map>().map((x) => x['text']?.toString() ?? '').join().trim();
      }
    } catch (_) {}
    return '';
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

    final url  = Uri.parse('${AppConfig.baseUrl}/v1beta/models/$_kModelName:generateContent');
    final body = jsonEncode({'contents': [{'role': 'user', 'parts': [{'text': prompt}]}]});

    final response = await http.post(url, headers: {'Content-Type': 'application/json'}, body: body).timeout(const Duration(seconds: 60));
    if (response.statusCode != 200) throw Exception('HTTP ${response.statusCode}');
    final data = jsonDecode(response.body) as Map<String, dynamic>;
    return _extractText(data);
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
      final script = await ConversationAiService.generateScriptFromText(widget.initialPhrase ?? kDefaultPhrase);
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
    Navigator.push(context, MaterialPageRoute(builder: (_) => ConversationChatScreen(script: script, scriptLines: lines)));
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
        leading: IconButton(icon: const Icon(Icons.arrow_back_ios_new_rounded, size: 18), color: AppTokens.textPrimary, onPressed: () => Navigator.pop(context)),
        title: Row(children: [
          Container(padding: const EdgeInsets.all(6), decoration: BoxDecoration(color: AppTokens.teal.withOpacity(0.12), borderRadius: BorderRadius.circular(8)), child: const Icon(Icons.forum_rounded, color: AppTokens.teal, size: 16)),
          const SizedBox(width: 10),
          const Text('Conversation Practice', style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700, color: AppTokens.textPrimary)),
        ]),
        actions: [
          IconButton(icon: const Icon(Icons.menu_book_rounded, size: 20), color: AppTokens.gold, tooltip: 'My Dictionary', onPressed: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const DictionaryScreen()))),
        ],
        bottom: const PreferredSize(preferredSize: Size.fromHeight(1), child: Divider(height: 1, color: AppTokens.border)),
      ),
      body: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(20),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // ── Info card ─────────────────────────────────────────────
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
                      const Icon(Icons.info_outline_rounded, size: 14, color: AppTokens.textSecondary),
                      const SizedBox(width: 6),
                      const Text('How it works', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: AppTokens.textSecondary)),
                    ]),
                    const SizedBox(height: 10),
                    _InfoRow(icon: Icons.edit_rounded, text: 'Paste your A:/B: script, or tap Generate'),
                    _InfoRow(icon: Icons.smart_toy_rounded, text: 'B speaks first automatically'),
                    _InfoRow(icon: Icons.translate_rounded, text: 'Arabic hint appears before your turn'),
                    _InfoRow(icon: Icons.rule_rounded, text: 'AI or local marking — toggle in the chat'),
                    _InfoRow(icon: Icons.touch_app_rounded, text: 'Long-press any word to save to dictionary'),
                  ],
                ),
              ),
              const SizedBox(height: 20),

              // ── Script header ─────────────────────────────────────────
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  const Text('Conversation Script', style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600, color: AppTokens.textPrimary)),
                  GestureDetector(
                    onTap: _loadingExample ? null : _loadExample,
                    child: AnimatedContainer(
                      duration: const Duration(milliseconds: 200),
                      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                      decoration: BoxDecoration(
                        color: _loadingExample ? AppTokens.bgElevated : AppTokens.teal.withOpacity(0.12),
                        borderRadius: BorderRadius.circular(20),
                        border: Border.all(color: _loadingExample ? AppTokens.border : AppTokens.teal.withOpacity(0.4)),
                      ),
                      child: Row(mainAxisSize: MainAxisSize.min, children: [
                        _loadingExample
                            ? const SizedBox(width: 12, height: 12, child: CircularProgressIndicator(strokeWidth: 2, color: AppTokens.teal))
                            : const Icon(Icons.auto_awesome_rounded, size: 13, color: AppTokens.teal),
                        const SizedBox(width: 5),
                        Text(_loadingExample ? 'Generating…' : 'Generate', style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: AppTokens.teal)),
                      ]),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 10),

              // ── Script textarea ───────────────────────────────────────
              Container(
                decoration: BoxDecoration(
                  color: AppTokens.bgCard,
                  borderRadius: BorderRadius.circular(AppTokens.radiusMd),
                  border: Border.all(color: AppTokens.border),
                ),
                child: TextField(
                  controller: _scriptController,
                  maxLines: 14,
                  style: const TextStyle(color: AppTokens.textPrimary, fontSize: 14, fontFamily: 'monospace', height: 1.6),
                  decoration: const InputDecoration(
                    hintText: 'B: Guten Morgen! Wie heißen Sie?\nA: Ich heiße ...\nB: ...',
                    hintStyle: TextStyle(color: AppTokens.textMuted, fontFamily: 'monospace'),
                    contentPadding: EdgeInsets.all(16),
                    border: InputBorder.none,
                  ),
                  onChanged: (_) => setState(() => _error = null),
                ),
              ),
              const SizedBox(height: 6),
              const Text('A: = your lines   B: = AI lines', style: TextStyle(fontSize: 11, color: AppTokens.textMuted)),

              if (_error != null) ...[
                const SizedBox(height: 12),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                  decoration: BoxDecoration(color: AppTokens.danger.withOpacity(0.08), borderRadius: BorderRadius.circular(AppTokens.radiusSm), border: Border.all(color: AppTokens.danger.withOpacity(0.35))),
                  child: Row(children: [
                    const Icon(Icons.error_outline, color: AppTokens.danger, size: 16),
                    const SizedBox(width: 8),
                    Expanded(child: Text(_error!, style: const TextStyle(color: AppTokens.danger, fontSize: 13))),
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
                  label: const Text('Start Conversation', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: AppTokens.teal,
                    foregroundColor: Colors.white,
                    elevation: 0,
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(AppTokens.radiusMd)),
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
        Expanded(child: Text(text, style: const TextStyle(fontSize: 13, color: AppTokens.textSecondary, height: 1.4))),
      ]),
    );
  }
}

// ── Chat Screen ───────────────────────────────────────────────────────────
class ConversationChatScreen extends StatefulWidget {
  final String script;
  final List<ScriptLine> scriptLines;
  const ConversationChatScreen({super.key, required this.script, required this.scriptLines});
  @override
  State<ConversationChatScreen> createState() => _ConversationChatScreenState();
}

class _ConversationChatScreenState extends State<ConversationChatScreen> {
  final _controller        = TextEditingController();
  final _scrollController  = ScrollController();
  final List<ChatMessage> _messages = [];

  int  _lineIndex        = 0;
  bool _waitingForUser   = false;
  bool _evaluating       = false;
  bool _finished         = false;
  bool _loadingTranslation = false;
  int  _attemptCount     = 0;

  // ── Marking mode ──────────────────────────────────────────────────────
  MarkingMode _markingMode = MarkingMode.local;
  bool _loadedMode = false;

  // ── Session stats ─────────────────────────────────────────────────────
  int _totalAnswered = 0;
  int _totalCorrect  = 0;

  @override
  void initState() {
    super.initState();
    _loadMode();
    _advance();
  }

  Future<void> _loadMode() async {
    final mode = await MarkingPreference.load();
    if (mounted) setState(() { _markingMode = mode; _loadedMode = true; });
  }

  @override
  void dispose() { _controller.dispose(); _scrollController.dispose(); super.dispose(); }

  // ── Advance through script ────────────────────────────────────────────
  Future<void> _advance() async {
    final lines = widget.scriptLines;
    while (_lineIndex < lines.length && lines[_lineIndex].role == 'B') {
      _messages.add(ChatMessage(text: lines[_lineIndex].text, type: MessageType.ai));
      _lineIndex++;
    }
    if (_lineIndex >= lines.length) {
      _finished = true;
      _messages.add(ChatMessage(text: '🎉 Conversation complete! Excellent work!', type: MessageType.coaching));
      if (mounted) setState(() {});
      _scrollToBottom();
      return;
    }
    _attemptCount = 0;
    _waitingForUser = false;
    _loadingTranslation = true;
    if (mounted) setState(() {});
    _scrollToBottom();

    final arabic = await DictionaryService.quickTranslateToArabic(lines[_lineIndex].text);
    if (!mounted) return;
    setState(() {
      _loadingTranslation = false;
      if (arabic.isNotEmpty) _messages.add(ChatMessage(text: arabic, type: MessageType.translationHint));
      _waitingForUser = true;
    });
    _scrollToBottom();
  }

  // ── Submit answer ─────────────────────────────────────────────────────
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

    // ── Call the right marker ─────────────────────────────────────────
    MarkingResult result;
    if (_markingMode == MarkingMode.ai) {
      result = await MarkingService.markWithAi(
        correctAnswer: expected,
        userAnswer: userText,
        exerciseType: 'conversation',
        sentenceContext: 'Conversation script line. Expected: "$expected"',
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
      }
    });
    _scrollToBottom();
  }

  void _skip() {
    if (!_waitingForUser || _finished) return;
    final expected = widget.scriptLines[_lineIndex].text;
    setState(() {
      _messages.add(ChatMessage(text: '⏭ Skipped — the line was: "$expected"', type: MessageType.coaching));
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
      _totalAnswered = 0;
      _totalCorrect = 0;
      _controller.clear();
    });
    _advance();
  }

  void _scrollToBottom() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_scrollController.hasClients) {
        _scrollController.animateTo(_scrollController.position.maxScrollExtent, duration: const Duration(milliseconds: 300), curve: Curves.easeOut);
      }
    });
  }

  void _showScript() {
    showModalBottomSheet(
      context: context,
      backgroundColor: AppTokens.bgCard,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(20))),
      builder: (ctx) => Padding(
        padding: const EdgeInsets.all(24),
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(children: [
                Container(padding: const EdgeInsets.all(6), decoration: BoxDecoration(color: AppTokens.teal.withOpacity(0.12), borderRadius: BorderRadius.circular(8)), child: const Icon(Icons.article_rounded, color: AppTokens.teal, size: 14)),
                const SizedBox(width: 10),
                const Text('Full Script', style: TextStyle(fontWeight: FontWeight.w700, fontSize: 15, color: AppTokens.textPrimary)),
                const Spacer(),
                IconButton(icon: const Icon(Icons.close_rounded, size: 18), color: AppTokens.textSecondary, onPressed: () => Navigator.pop(ctx)),
              ]),
              const SizedBox(height: 4),
              Row(children: [
                const Icon(Icons.touch_app, size: 11, color: AppTokens.textMuted),
                const SizedBox(width: 4),
                const Text('long-press any word to save to dictionary', style: TextStyle(fontSize: 10, color: AppTokens.textMuted)),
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
                        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                          if (prefix.isNotEmpty)
                            Container(
                              margin: const EdgeInsets.only(right: 8, top: 1),
                              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                              decoration: BoxDecoration(
                                color: isA ? AppTokens.accent.withOpacity(0.15) : AppTokens.teal.withOpacity(0.15),
                                borderRadius: BorderRadius.circular(5),
                              ),
                              child: Text(prefix, style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: isA ? AppTokens.accent : AppTokens.teal)),
                            ),
                          Expanded(child: TappableWordText(text: content, style: const TextStyle(color: AppTokens.textPrimary, fontSize: 13, height: 1.6))),
                        ]),
                      );
                    }).toList(),
                  ),
                ),
              ),
              const SizedBox(height: 16),
              SizedBox(width: double.infinity, child: ElevatedButton(onPressed: () => Navigator.pop(ctx), style: ElevatedButton.styleFrom(backgroundColor: AppTokens.teal, foregroundColor: Colors.white, elevation: 0, shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(AppTokens.radiusSm))), child: const Text('Close'))),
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
    final accuracy = _totalAnswered == 0 ? null : (_totalCorrect / _totalAnswered * 100).round();

    return Scaffold(
      backgroundColor: AppTokens.bgDeep,
      appBar: AppBar(
        backgroundColor: AppTokens.bgCard,
        elevation: 0,
        surfaceTintColor: Colors.transparent,
        titleSpacing: 0,
        leading: IconButton(icon: const Icon(Icons.arrow_back_ios_new_rounded, size: 18), color: AppTokens.textPrimary, onPressed: () => Navigator.pop(context)),
        title: Row(children: [
          Container(padding: const EdgeInsets.all(6), decoration: BoxDecoration(color: AppTokens.teal.withOpacity(0.12), borderRadius: BorderRadius.circular(8)), child: const Icon(Icons.forum_rounded, color: AppTokens.teal, size: 14)),
          const SizedBox(width: 10),
          const Text('Conversation', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700, color: AppTokens.textPrimary)),
        ]),
        actions: [
          // ── Marking mode toggle ──────────────────────────────────────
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
          IconButton(icon: const Icon(Icons.article_outlined, size: 20), color: AppTokens.textSecondary, tooltip: 'View script', onPressed: _showScript),
          IconButton(icon: const Icon(Icons.refresh_rounded, size: 20), color: AppTokens.textSecondary, tooltip: 'Restart', onPressed: _restart),
          IconButton(icon: const Icon(Icons.menu_book_rounded, size: 20), color: AppTokens.gold, tooltip: 'My Dictionary', onPressed: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const DictionaryScreen()))),
        ],
        bottom: const PreferredSize(preferredSize: Size.fromHeight(1), child: Divider(height: 1, color: AppTokens.border)),
      ),
      body: Column(
        children: [
          // ── Progress + stats bar ───────────────────────────────────────
          Container(
            padding: const EdgeInsets.fromLTRB(16, 10, 16, 10),
            color: AppTokens.bgCard,
            child: Column(children: [
              Row(children: [
                // Role badges
                _RoleBadge(label: 'You', role: 'A', color: AppTokens.accent),
                const SizedBox(width: 6),
                const Icon(Icons.swap_horiz, size: 14, color: AppTokens.textMuted),
                const SizedBox(width: 6),
                _RoleBadge(label: 'AI', role: 'B', color: AppTokens.teal),
                const Spacer(),
                // Accuracy pill
                if (accuracy != null) ...[
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                    decoration: BoxDecoration(
                      color: accuracy >= 70 ? AppTokens.teal.withOpacity(0.12) : AppTokens.danger.withOpacity(0.12),
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: Text('$accuracy% acc', style: TextStyle(fontSize: 10, fontWeight: FontWeight.w700, color: accuracy >= 70 ? AppTokens.teal : AppTokens.danger)),
                  ),
                  const SizedBox(width: 8),
                ],
                // Line counter
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                  decoration: BoxDecoration(color: AppTokens.bgElevated, borderRadius: BorderRadius.circular(12)),
                  child: Text('$_lineIndex / $total', style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w600, color: AppTokens.textSecondary)),
                ),
              ]),
              const SizedBox(height: 8),
              ClipRRect(
                borderRadius: BorderRadius.circular(4),
                child: LinearProgressIndicator(
                  value: progress,
                  minHeight: 5,
                  backgroundColor: AppTokens.bgElevated,
                  valueColor: const AlwaysStoppedAnimation<Color>(AppTokens.teal),
                ),
              ),
            ]),
          ),

          // ── Messages list ──────────────────────────────────────────────
          Expanded(
            child: ListView.builder(
              controller: _scrollController,
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
              itemCount: _messages.length + (_evaluating || _loadingTranslation ? 1 : 0),
              itemBuilder: (_, i) {
                if (i == _messages.length) return _TypingBubble(label: _evaluating ? 'Checking…' : 'Translating…');
                return _buildMessage(_messages[i]);
              },
            ),
          ),

          // ── Input area ─────────────────────────────────────────────────
          if (!_finished) _buildInputBar(),
          if (_finished) _buildFinishedBar(),
        ],
      ),
    );
  }

  // ── Message router ────────────────────────────────────────────────────
  Widget _buildMessage(ChatMessage msg) {
    switch (msg.type) {
      case MessageType.translationHint:  return _TranslationHintBubble(text: msg.text);
      case MessageType.coaching:         return _CoachingBubble(text: msg.text);
      case MessageType.result:           return _ResultBubble(msg: msg, markingMode: _markingMode);
      case MessageType.ai:               return _AiBubble(text: msg.text, time: msg.time);
      case MessageType.user:             return _UserBubble(text: msg.text, time: msg.time);
    }
  }

  // ── Input bar ─────────────────────────────────────────────────────────
  Widget _buildInputBar() {
    return Container(
      padding: const EdgeInsets.fromLTRB(8, 8, 12, 16),
      decoration: const BoxDecoration(
        color: AppTokens.bgCard,
        border: Border(top: BorderSide(color: AppTokens.border)),
      ),
      child: SafeArea(
        top: false,
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            // Skip
            IconButton(
              onPressed: (_waitingForUser && !_evaluating) ? _skip : null,
              icon: const Icon(Icons.skip_next_rounded),
              color: AppTokens.textMuted,
              tooltip: 'Skip this line',
            ),
            // Text field
            Expanded(
              child: TextField(
                controller: _controller,
                enabled: _waitingForUser && !_evaluating,
                style: const TextStyle(color: AppTokens.textPrimary, fontSize: 15),
                maxLines: null,
                minLines: 1,
                keyboardType: TextInputType.multiline,
                textCapitalization: TextCapitalization.sentences,
                decoration: InputDecoration(
                  hintText: _loadingTranslation
                      ? 'Loading translation…'
                      : _waitingForUser
                          ? 'Type your line (Role A)…'
                          : 'Wait for B…',
                  hintStyle: const TextStyle(color: AppTokens.textMuted),
                  filled: true,
                  fillColor: AppTokens.bgElevated,
                  contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                  border: OutlineInputBorder(borderRadius: BorderRadius.circular(24), borderSide: BorderSide.none),
                  focusedBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(24), borderSide: const BorderSide(color: AppTokens.accent, width: 1.5)),
                ),
              ),
            ),
            const SizedBox(width: 4),
            // Hint button
            IconButton(
              tooltip: 'Show what to say',
              color: (_waitingForUser && !_evaluating) ? AppTokens.gold : AppTokens.textMuted.withOpacity(0.4),
              onPressed: (_waitingForUser && !_evaluating) ? _showHint : null,
              icon: const Icon(Icons.lightbulb_outline_rounded),
            ),
            const SizedBox(width: 2),
            // Send
            AnimatedContainer(
              duration: const Duration(milliseconds: 150),
              child: ElevatedButton(
                onPressed: (_waitingForUser && !_evaluating) ? _submit : null,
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
      ),
    );
  }

  Widget _buildFinishedBar() {
    final pct = _totalAnswered == 0 ? 0 : (_totalCorrect / _totalAnswered * 100).round();
    return Container(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 20),
      decoration: const BoxDecoration(color: AppTokens.bgCard, border: Border(top: BorderSide(color: AppTokens.border))),
      child: SafeArea(
        top: false,
        child: Column(
          children: [
            // Final score
            Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(vertical: 12),
              decoration: BoxDecoration(
                color: AppTokens.teal.withOpacity(0.08),
                borderRadius: BorderRadius.circular(AppTokens.radiusSm),
                border: Border.all(color: AppTokens.teal.withOpacity(0.3)),
              ),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  const Text('🎉', style: TextStyle(fontSize: 20)),
                  const SizedBox(width: 10),
                  Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
                    const Text('Session complete', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: AppTokens.teal)),
                    Text('$_totalCorrect / $_totalAnswered correct  ·  $pct%', style: const TextStyle(fontSize: 11, color: AppTokens.textSecondary)),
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
                label: const Text('Practice Again', style: TextStyle(fontWeight: FontWeight.w600)),
                style: OutlinedButton.styleFrom(
                  foregroundColor: AppTokens.teal,
                  side: BorderSide(color: AppTokens.teal.withOpacity(0.5)),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(AppTokens.radiusSm)),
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
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(20))),
      builder: (ctx) => Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(children: [
              Container(padding: const EdgeInsets.all(6), decoration: BoxDecoration(color: AppTokens.gold.withOpacity(0.12), borderRadius: BorderRadius.circular(8)), child: const Icon(Icons.lightbulb_rounded, color: AppTokens.gold, size: 14)),
              const SizedBox(width: 10),
              const Text('What you should say:', style: TextStyle(fontWeight: FontWeight.w700, fontSize: 15, color: AppTokens.textPrimary)),
            ]),
            const SizedBox(height: 14),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: AppTokens.gold.withOpacity(0.07),
                borderRadius: BorderRadius.circular(AppTokens.radiusSm),
                border: Border.all(color: AppTokens.gold.withOpacity(0.3)),
              ),
              child: TappableWordText(text: expected, style: const TextStyle(color: AppTokens.textPrimary, fontSize: 16, height: 1.5, fontWeight: FontWeight.w500)),
            ),
            const SizedBox(height: 8),
            const Text('💡 Long-press any word to save it', style: TextStyle(fontSize: 11, color: AppTokens.textMuted)),
            const SizedBox(height: 16),
            SizedBox(
              width: double.infinity,
              child: ElevatedButton(
                onPressed: () => Navigator.pop(ctx),
                style: ElevatedButton.styleFrom(backgroundColor: AppTokens.gold, foregroundColor: Colors.black, elevation: 0, shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(AppTokens.radiusSm))),
                child: const Text('Got it', style: TextStyle(fontWeight: FontWeight.w700)),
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
                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                  decoration: BoxDecoration(
                    color: AppTokens.accent,
                    borderRadius: const BorderRadius.only(
                      topLeft: Radius.circular(18), topRight: Radius.circular(18),
                      bottomLeft: Radius.circular(18), bottomRight: Radius.circular(4),
                    ),
                  ),
                  child: Text(text, style: const TextStyle(color: Colors.white, fontSize: 15, height: 1.4)),
                ),
                const SizedBox(height: 2),
                Text(_fmt(time), style: const TextStyle(fontSize: 10, color: AppTokens.textMuted)),
              ],
            ),
          ),
          const SizedBox(width: 8),
          CircleAvatar(radius: 15, backgroundColor: AppTokens.accent.withOpacity(0.2), child: const Text('A', style: TextStyle(color: AppTokens.accent, fontSize: 11, fontWeight: FontWeight.bold))),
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
          CircleAvatar(radius: 15, backgroundColor: AppTokens.teal.withOpacity(0.2), child: const Text('B', style: TextStyle(color: AppTokens.teal, fontSize: 11, fontWeight: FontWeight.bold))),
          const SizedBox(width: 8),
          Flexible(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                  decoration: BoxDecoration(
                    color: AppTokens.bgCard,
                    border: Border.all(color: AppTokens.border),
                    borderRadius: const BorderRadius.only(
                      topLeft: Radius.circular(18), topRight: Radius.circular(18),
                      bottomRight: Radius.circular(18), bottomLeft: Radius.circular(4),
                    ),
                  ),
                  child: TappableWordText(text: text, style: const TextStyle(color: AppTokens.textPrimary, fontSize: 15, height: 1.4)),
                ),
                const SizedBox(height: 2),
                Text(_fmt(time), style: const TextStyle(fontSize: 10, color: AppTokens.textMuted)),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

// ── Rich result bubble ────────────────────────────────────────────────────────

class _ResultBubble extends StatelessWidget {
  const _ResultBubble({required this.msg, required this.markingMode});
  final ChatMessage msg;
  final MarkingMode markingMode;

  @override
  Widget build(BuildContext context) {
    final result   = msg.markingResult!;
    final expected = msg.expectedText!;
    final isCorrect = result.correct;
    final color     = isCorrect ? AppTokens.teal : AppTokens.danger;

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
            // ── Status row ─────────────────────────────────────────────
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 10, 12, 6),
              child: Row(children: [
                Icon(isCorrect ? Icons.check_circle_rounded : Icons.cancel_rounded, color: color, size: 18),
                const SizedBox(width: 8),
                Expanded(child: Text(result.feedback, style: TextStyle(color: color, fontSize: 13, fontWeight: FontWeight.w600))),
                // Score pill
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                  decoration: BoxDecoration(color: color.withOpacity(0.12), borderRadius: BorderRadius.circular(12), border: Border.all(color: color.withOpacity(0.4))),
                  child: Text('${result.scorePercent}%', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: color)),
                ),
                if (markingMode == MarkingMode.ai) ...[
                  const SizedBox(width: 6),
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 2),
                    decoration: BoxDecoration(color: AppTokens.teal.withOpacity(0.1), borderRadius: BorderRadius.circular(5)),
                    child: const Row(mainAxisSize: MainAxisSize.min, children: [
                      Icon(Icons.auto_awesome_rounded, size: 9, color: AppTokens.teal),
                      SizedBox(width: 2),
                      Text('AI', style: TextStyle(fontSize: 9, fontWeight: FontWeight.w700, color: AppTokens.teal)),
                    ]),
                  ),
                ],
              ]),
            ),

            // ── Diff display of user's answer ──────────────────────────
            if (result.diff.isNotEmpty)
              Padding(
                padding: const EdgeInsets.fromLTRB(12, 2, 12, 8),
                child: Wrap(
                  spacing: 4, runSpacing: 4,
                  children: result.diff.map((dw) {
                    Color bg; Color fg; bool strike = false;
                    switch (dw.status) {
                      case DiffStatus.correct: bg = AppTokens.teal.withOpacity(0.1); fg = AppTokens.teal;
                      case DiffStatus.wrong:   bg = AppTokens.danger.withOpacity(0.12); fg = AppTokens.danger; strike = true;
                      case DiffStatus.missing: bg = AppTokens.orange.withOpacity(0.12); fg = AppTokens.orange;
                    }
                    return Container(
                      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                      decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(5)),
                      child: Text(dw.word, style: TextStyle(color: fg, fontSize: 13, fontWeight: FontWeight.w500, decoration: strike ? TextDecoration.lineThrough : null, decorationColor: fg)),
                    );
                  }).toList(),
                ),
              )
            else
              Padding(
                padding: const EdgeInsets.fromLTRB(12, 2, 12, 8),
                child: Text(msg.text, style: const TextStyle(color: AppTokens.textSecondary, fontSize: 13, fontStyle: FontStyle.italic)),
              ),

            // ── Correct answer (if wrong) ──────────────────────────────
            if (!isCorrect) ...[
              const Divider(height: 1, color: AppTokens.border),
              Padding(
                padding: const EdgeInsets.fromLTRB(12, 8, 12, 2),
                child: const Text('Correct answer:', style: TextStyle(fontSize: 10, color: AppTokens.textMuted)),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(12, 2, 12, 8),
                child: TappableWordText(text: expected, style: const TextStyle(color: AppTokens.textPrimary, fontSize: 13, fontWeight: FontWeight.w600, height: 1.4)),
              ),
            ],

            // ── Arabic explanation (AI + wrong only) ───────────────────
            if (!isCorrect && result.arabicExplanation.isNotEmpty) ...[
              const Divider(height: 1, color: AppTokens.border),
              Padding(
                padding: const EdgeInsets.fromLTRB(12, 10, 12, 12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    Row(mainAxisAlignment: MainAxisAlignment.end, children: [
                      const Text('ليه غلط؟', style: TextStyle(fontSize: 10, fontWeight: FontWeight.w700, color: AppTokens.gold)),
                      const SizedBox(width: 5),
                      const Icon(Icons.lightbulb_rounded, size: 12, color: AppTokens.gold),
                    ]),
                    const SizedBox(height: 6),
                    Container(
                      width: double.infinity,
                      padding: const EdgeInsets.all(10),
                      decoration: BoxDecoration(
                        color: AppTokens.gold.withOpacity(0.06),
                        borderRadius: BorderRadius.circular(AppTokens.radiusSm),
                        border: Border.all(color: AppTokens.gold.withOpacity(0.25)),
                      ),
                      child: Directionality(
                        textDirection: TextDirection.rtl,
                        child: Text(result.arabicExplanation, style: const TextStyle(color: AppTokens.textPrimary, fontSize: 13, height: 1.6), textAlign: TextAlign.right),
                      ),
                    ),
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

// ── Translation hint bubble ───────────────────────────────────────────────────

class _TranslationHintBubble extends StatelessWidget {
  const _TranslationHintBubble({required this.text});
  final String text;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        decoration: BoxDecoration(
          color: AppTokens.gold.withOpacity(0.07),
          borderRadius: BorderRadius.circular(AppTokens.radiusMd),
          border: Border.all(color: AppTokens.gold.withOpacity(0.35)),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(children: [
              const Icon(Icons.translate_rounded, size: 13, color: AppTokens.gold),
              const SizedBox(width: 6),
              const Expanded(child: Text('ما يجب أن تقوله — now say it in the lesson language:', style: TextStyle(fontSize: 11, color: AppTokens.gold, fontWeight: FontWeight.w600))),
            ]),
            const SizedBox(height: 8),
            Directionality(
              textDirection: TextDirection.rtl,
              child: TappableWordText(
                text: text,
                style: const TextStyle(color: AppTokens.textPrimary, fontSize: 17, height: 1.5, fontWeight: FontWeight.w500),
                textDirection: TextDirection.rtl,
                alignment: WrapAlignment.start,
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
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        decoration: BoxDecoration(
          color: AppTokens.bgElevated,
          borderRadius: BorderRadius.circular(AppTokens.radiusSm),
          border: Border.all(color: AppTokens.border),
        ),
        child: TappableWordText(
          text: text,
          style: const TextStyle(color: AppTokens.textSecondary, fontSize: 13, fontStyle: FontStyle.italic, height: 1.5),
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
          CircleAvatar(radius: 15, backgroundColor: AppTokens.teal.withOpacity(0.2), child: const Text('B', style: TextStyle(color: AppTokens.teal, fontSize: 11, fontWeight: FontWeight.bold))),
          const SizedBox(width: 8),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
            decoration: BoxDecoration(
              color: AppTokens.bgCard,
              border: Border.all(color: AppTokens.border),
              borderRadius: const BorderRadius.only(topLeft: Radius.circular(18), topRight: Radius.circular(18), bottomRight: Radius.circular(18), bottomLeft: Radius.circular(4)),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                _Dot(delay: 0), const SizedBox(width: 4),
                _Dot(delay: 150), const SizedBox(width: 4),
                _Dot(delay: 300),
                if (label.isNotEmpty) ...[
                  const SizedBox(width: 8),
                  Text(label, style: const TextStyle(fontSize: 11, color: AppTokens.textMuted)),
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
    _ctrl = AnimationController(vsync: this, duration: const Duration(milliseconds: 600));
    _anim = Tween(begin: 0.3, end: 1.0).animate(CurvedAnimation(parent: _ctrl, curve: Curves.easeInOut));
    Future.delayed(Duration(milliseconds: widget.delay), () { if (mounted) _ctrl.repeat(reverse: true); });
  }

  @override
  void dispose() { _ctrl.dispose(); super.dispose(); }

  @override
  Widget build(BuildContext context) {
    return FadeTransition(
      opacity: _anim,
      child: Container(width: 7, height: 7, decoration: const BoxDecoration(color: AppTokens.textMuted, shape: BoxShape.circle)),
    );
  }
}

// ── Role badge ────────────────────────────────────────────────────────────────

class _RoleBadge extends StatelessWidget {
  const _RoleBadge({required this.label, required this.role, required this.color});
  final String label, role;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        CircleAvatar(radius: 10, backgroundColor: color.withOpacity(0.18), child: Text(role, style: TextStyle(color: color, fontSize: 10, fontWeight: FontWeight.bold))),
        const SizedBox(width: 5),
        Text(label, style: TextStyle(fontSize: 12, color: color, fontWeight: FontWeight.w600)),
      ],
    );
  }
}

// ── Helpers ───────────────────────────────────────────────────────────────────

String _fmt(DateTime t) =>
    '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}'; 