
import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_sound/flutter_sound.dart';
import 'package:flutter_tts/flutter_tts.dart';
import 'package:path_provider/path_provider.dart';
import 'package:permission_handler/permission_handler.dart';

import 'package:ramotrainer/consts.dart';
import 'package:ramotrainer/main_file_api_service.dart';
import 'package:ramotrainer/marking_service.dart';
import 'main.dart';
import 'dictionary_service.dart';

// ─────────────────────────────────────────────────────────────────────────────
// Shared config
// ─────────────────────────────────────────────────────────────────────────────

const String kDefaultPhrase =
    'ich bin sehr technikaffin: Ich arbeite sicher mit Computern. '
    'verschiedenen Programmen und habe praktische Erfahrung in der Anwendungsentwicklung. '
    'Deshalb lerne ich neue Software und Systeme – wie CRM-Tools oder Ticketing-Systeme – sehr schnell';

const kDefaultPhraseByLang = <String, String>{
  'de': 'Ich möchte mein Deutsch verbessern. '
      'Deshalb übe ich jeden Tag neue Sätze. '
      'Mit der Zeit werde ich immer besser.',
  'en': 'I want to improve my English. '
      'That is why I practise new sentences every day. '
      'Over time I will get better and better.',
};

String defaultPhraseFor(String lang) {
  assert(lang == 'de' || lang == 'en', 'Unsupported lang: $lang');
  return kDefaultPhraseByLang[lang] ?? kDefaultPhraseByLang['de']!;
}

// ─────────────────────────────────────────────────────────────────────────────
// Models
// ─────────────────────────────────────────────────────────────────────────────

class ScriptLine {
  final String role; // 'A' or 'B'
  final String text;
  ScriptLine(this.role, this.text);
}

enum MessageType { user, ai, coaching, translationHint, result }

/// Holds a completed A-turn: the recording path + the star rating the user gave
class VoiceAnswer {
  final String recordingPath;
  int starRating; // 1–5, 0 = skipped/unrated
  VoiceAnswer({required this.recordingPath, this.starRating = 0});
}

class ChatMessage {
  final String text;
  final MessageType type;
  final DateTime time;
  /// Only set for MessageType.user (voice turns)
  final VoiceAnswer? voiceAnswer;

  ChatMessage({
    required this.text,
    required this.type,
    this.voiceAnswer,
  }) : time = DateTime.now();

  bool get isUser => type == MessageType.user;
  bool get isCoaching => type == MessageType.coaching;
  bool get isTranslationHint => type == MessageType.translationHint;
  bool get isResult => type == MessageType.result;
}

// ─────────────────────────────────────────────────────────────────────────────
// Script parser
// ─────────────────────────────────────────────────────────────────────────────

List<ScriptLine> parseScript(String script) {
  final lines = <ScriptLine>[];
  for (final raw in script.split('\n')) {
    final line = raw.trim();
    if (line.startsWith('A:'))
      lines.add(ScriptLine('A', line.substring(2).trim()));
    else if (line.startsWith('B:'))
      lines.add(ScriptLine('B', line.substring(2).trim()));
  }
  return lines;
}

// ─────────────────────────────────────────────────────────────────────────────
// AI Service
// ─────────────────────────────────────────────────────────────────────────────

class ConversationAiService {
  static Future<String> generateScriptFromText(String text) async {
    final lang = AppConfig.learningLang;
    final langName = lang == 'en' ? 'English' : 'German';

    final prompt =
        'Convert the text below into a realistic dialogue between two people (A and B).\n\n'
        'Rules:\n'
        '- B always speaks FIRST\n'
        '- A is the learner — use ONLY words/ideas from the original text in A\'s lines\n'
        '- B asks questions/reactions to guide A\n'
        '- Each line starts with A: or B:\n'
        '- One or two sentences per line max\n'
        '- Language: $langName ONLY\n'
        '- 10 to 20 lines total\n'
        '- Output ONLY the A:/B: lines, nothing else\n\n'
        'Text:\n\n$text';
    return await AiService.ask(prompt);
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Setup Screen
// ─────────────────────────────────────────────────────────────────────────────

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
      final script = await ConversationAiService.generateScriptFromText(
        widget.initialPhrase ?? defaultPhraseFor(AppConfig.learningLang),
      );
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
        title: Row(
          children: [
            Container(
              padding: const EdgeInsets.all(6),
              decoration: BoxDecoration(
                color: AppTokens.teal.withOpacity(0.12),
                borderRadius: BorderRadius.circular(8),
              ),
              child: const Icon(Icons.forum_rounded, color: AppTokens.teal, size: 16),
            ),
            const SizedBox(width: 10),
            const Text(
              'Conversation Practice',
              style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700, color: AppTokens.textPrimary),
            ),
          ],
        ),
        actions: [
          IconButton(
            icon: const Icon(Icons.menu_book_rounded, size: 20),
            color: AppTokens.gold,
            tooltip: 'My Dictionary',
            onPressed: () => Navigator.push(
              context,
              MaterialPageRoute(builder: (_) => const DictionaryScreen()),
            ),
          ),
        ],
        bottom: const PreferredSize(
          preferredSize: Size.fromHeight(1),
          child: Divider(height: 1, color: AppTokens.border),
        ),
      ),
      body: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(20),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // ── Info card ──────────────────────────────────────────────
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
                    Row(
                      children: [
                        const Icon(Icons.info_outline_rounded, size: 14, color: AppTokens.textSecondary),
                        const SizedBox(width: 6),
                        const Text(
                          'How it works',
                          style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: AppTokens.textSecondary),
                        ),
                      ],
                    ),
                    const SizedBox(height: 10),
                    _InfoRow(icon: Icons.edit_rounded, text: 'Paste your A:/B: script, or tap Generate'),
                    _InfoRow(icon: Icons.volume_up_rounded, text: 'B line is read aloud by TTS automatically'),
                    _InfoRow(icon: Icons.translate_rounded, text: 'Arabic hint appears before your turn'),
                    _InfoRow(icon: Icons.mic_rounded, text: 'Tap to record your spoken answer'),
                    _InfoRow(icon: Icons.play_circle_outline_rounded, text: 'Play back your recording to review it'),
                    _InfoRow(icon: Icons.star_rounded, text: 'Rate yourself 1–5 stars, or skip to move on'),
                    _InfoRow(icon: Icons.chat_bubble_outline_rounded, text: 'ناقش مع AI — ask questions anytime'),
                    _InfoRow(icon: Icons.touch_app_rounded, text: 'Long-press any word to save to dictionary'),
                  ],
                ),
              ),
              const SizedBox(height: 20),

              // ── Script header ──────────────────────────────────────────
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  const Text(
                    'Conversation Script',
                    style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600, color: AppTokens.textPrimary),
                  ),
                  GestureDetector(
                    onTap: _loadingExample ? null : _loadExample,
                    child: AnimatedContainer(
                      duration: const Duration(milliseconds: 200),
                      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                      decoration: BoxDecoration(
                        color: _loadingExample ? AppTokens.bgElevated : AppTokens.teal.withOpacity(0.12),
                        borderRadius: BorderRadius.circular(20),
                        border: Border.all(
                          color: _loadingExample ? AppTokens.border : AppTokens.teal.withOpacity(0.4),
                        ),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          _loadingExample
                              ? const SizedBox(
                                  width: 12, height: 12,
                                  child: CircularProgressIndicator(strokeWidth: 2, color: AppTokens.teal),
                                )
                              : const Icon(Icons.auto_awesome_rounded, size: 13, color: AppTokens.teal),
                          const SizedBox(width: 5),
                          Text(
                            _loadingExample ? 'Generating…' : 'Generate',
                            style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: AppTokens.teal),
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 10),

              // ── Script textarea ────────────────────────────────────────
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
                            height: 1.6,
                          ),
                          decoration: const InputDecoration(
                            hintText: 'B: Guten Morgen! Wie heißen Sie?\nA: Ich heiße ...\nB: ...',
                            hintStyle: TextStyle(color: AppTokens.textMuted, fontFamily: 'monospace'),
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
                  child: Row(
                    children: [
                      const Icon(Icons.error_outline, color: AppTokens.danger, size: 16),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(_error!, style: const TextStyle(color: AppTokens.danger, fontSize: 13)),
                      ),
                    ],
                  ),
                ),
              ],
              const SizedBox(height: 20),

              // ── Start button ───────────────────────────────────────────
              SizedBox(
                width: double.infinity,
                height: 52,
                child: ElevatedButton.icon(
                  onPressed: _start,
                  icon: const Icon(Icons.play_arrow_rounded, size: 22),
                  label: const Text(
                    'Start Conversation',
                    style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
                  ),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: AppTokens.teal,
                    foregroundColor: Colors.white,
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
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Shimmer placeholder
// ─────────────────────────────────────────────────────────────────────────────

class _ScriptShimmer extends StatefulWidget {
  const _ScriptShimmer({super.key});
  @override
  State<_ScriptShimmer> createState() => _ScriptShimmerState();
}

class _ScriptShimmerState extends State<_ScriptShimmer>
    with SingleTickerProviderStateMixin {
  late AnimationController _ctrl;
  late Animation<double> _anim;

  static const _lines = [
    (true, 0.72), (false, 0.55), (true, 0.65), (false, 0.48),
    (true, 0.78), (false, 0.60), (true, 0.50), (false, 0.70),
  ];

  @override
  void initState() {
    super.initState();
    _ctrl = AnimationController(vsync: this, duration: const Duration(milliseconds: 1200));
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
              Row(
                children: [
                  Container(
                    width: 22, height: 16,
                    margin: const EdgeInsets.only(right: 8),
                    decoration: BoxDecoration(
                      color: (isB ? AppTokens.teal : AppTokens.accent).withOpacity(0.15 * _anim.value),
                      borderRadius: BorderRadius.circular(4),
                    ),
                  ),
                  Expanded(
                    child: FractionallySizedBox(
                      alignment: Alignment.centerLeft,
                      widthFactor: w,
                      child: Container(
                        height: 13,
                        decoration: BoxDecoration(
                          color: AppTokens.bgElevated.withOpacity(0.6 + 0.4 * _anim.value),
                          borderRadius: BorderRadius.circular(6),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 14),
            ],
          ],
        ),
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Info row (setup screen)
// ─────────────────────────────────────────────────────────────────────────────

class _InfoRow extends StatelessWidget {
  const _InfoRow({required this.icon, required this.text});
  final IconData icon;
  final String text;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(top: 6),
      child: Row(
        children: [
          Icon(icon, size: 13, color: AppTokens.teal),
          const SizedBox(width: 8),
          Expanded(
            child: Text(text,
                style: const TextStyle(fontSize: 13, color: AppTokens.textSecondary, height: 1.4)),
          ),
        ],
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Recording phase enum
// ─────────────────────────────────────────────────────────────────────────────

enum _RecordPhase {
  idle,        // waiting for user to tap record
  speakingB,   // TTS is playing the B line
  recording,   // mic is active, countdown running
  playback,    // user is listening to their own recording
  rating,      // user is choosing 1–5 stars
}

// ─────────────────────────────────────────────────────────────────────────────
// Chat Screen
// ─────────────────────────────────────────────────────────────────────────────

class ConversationChatScreen extends StatefulWidget {
  final String script;
  final List<ScriptLine> scriptLines;
  const ConversationChatScreen({
    super.key,
    required this.script,
    required this.scriptLines,
  });

  @override
  State<ConversationChatScreen> createState() => _ConversationChatScreenState();
}

class _ConversationChatScreenState extends State<ConversationChatScreen>
    with TickerProviderStateMixin {

  // ── Shared state ───────────────────────────────────────────────────────────
  final _scrollController = ScrollController();
  final List<ChatMessage> _messages = [];

  int _lineIndex = 0;
  bool _waitingForUser = false;
  bool _finished = false;
  bool _loadingTranslation = false;

  int _totalAnswered = 0;
  int _ratedAnswered = 0;  // only turns where user gave a star rating
  int _totalStars = 0;     // sum of star ratings (rated turns only)

  String? _currentHint;
  String? _lastHint;

  // ── TTS ────────────────────────────────────────────────────────────────────
  final FlutterTts _tts = FlutterTts();
  bool _ttsReady = false;

  // ── Recorder ───────────────────────────────────────────────────────────────
  final FlutterSoundRecorder _recorder = FlutterSoundRecorder();
  bool _recorderReady = false;
  String? _currentRecordingPath;

  // ── Player (for playback) ──────────────────────────────────────────────────
  final FlutterSoundPlayer _player = FlutterSoundPlayer();
  bool _playerReady = false;
  bool _isPlaying = false;

  // ── Countdown ──────────────────────────────────────────────────────────────
  static const int _recordSeconds = 40;
  int _secondsLeft = _recordSeconds;
  Timer? _countdownTimer;
  late AnimationController _arcCtrl;

  // ── Recording phase ────────────────────────────────────────────────────────
  _RecordPhase _recordPhase = _RecordPhase.idle;

  // ── Pending voice answer (after recording, before rating) ─────────────────
  VoiceAnswer? _pendingVoiceAnswer;

  // ─────────────────────────────────────────────────────────────────────────

  @override
  void initState() {
    super.initState();
    _arcCtrl = AnimationController(
      vsync: this,
      duration: const Duration(seconds: _recordSeconds),
    );
    _initTts();
    _initRecorder();
    _initPlayer();
    _advance();
  }

  // ── TTS ────────────────────────────────────────────────────────────────────

  Future<void> _initTts() async {
    final lang = AppConfig.learningLang == 'en' ? 'en-US' : 'de-DE';
    await _tts.setLanguage(lang);
    await _tts.setSpeechRate(0.42);
    await _tts.setPitch(1.0);
    await _tts.setVolume(1.0);
    if (mounted) setState(() => _ttsReady = true);
  }

  // ── Recorder ───────────────────────────────────────────────────────────────

  Future<void> _initRecorder() async {
    await _recorder.openRecorder();
    if (mounted) setState(() => _recorderReady = true);
  }

  // ── Player ─────────────────────────────────────────────────────────────────

  Future<void> _initPlayer() async {
    await _player.openPlayer();
    if (mounted) setState(() => _playerReady = true);
  }

  @override
  void dispose() {
    _tts.stop();
    _recorder.closeRecorder();
    _player.closePlayer();
    _countdownTimer?.cancel();
    _arcCtrl.dispose();
    _scrollController.dispose();
    super.dispose();
  }

  // ── Advance through script ─────────────────────────────────────────────────

  Future<void> _advance() async {
    final lines = widget.scriptLines;

    // Consume consecutive B lines
    while (_lineIndex < lines.length && lines[_lineIndex].role == 'B') {
      _messages.add(ChatMessage(text: lines[_lineIndex].text, type: MessageType.ai));
      _lineIndex++;
    }

    if (mounted) setState(() {});
    _scrollToBottom();

    if (_lineIndex >= lines.length) {
      setState(() => _finished = true);
      _messages.add(ChatMessage(text: '🎉 Conversation complete! Excellent work!', type: MessageType.coaching));
      if (mounted) setState(() {});
      _scrollToBottom();
      return;
    }

    _waitingForUser = false;
    _loadingTranslation = true;
    if (mounted) setState(() {});

    final arabic = await DictionaryService.quickTranslateToArabic(lines[_lineIndex].text);
    if (!mounted) return;

    setState(() {
      _loadingTranslation = false;
      _currentHint = arabic.isNotEmpty ? arabic : null;
      _lastHint = _currentHint;
      _waitingForUser = true;
      _recordPhase = _RecordPhase.idle;
    });
    _scrollToBottom();

    _playBLineThenArm();
  }

  // ── TTS: speak B line, then set phase to idle ──────────────────────────────

  Future<void> _playBLineThenArm() async {
    if (!_ttsReady) return;
    final lines = widget.scriptLines;

    String bText = '';
    for (int i = _lineIndex - 1; i >= 0; i--) {
      if (lines[i].role == 'B') { bText = lines[i].text; break; }
    }
    if (bText.isEmpty) return;

    setState(() => _recordPhase = _RecordPhase.speakingB);

    _tts.setCompletionHandler(() {
      if (mounted && _recordPhase == _RecordPhase.speakingB) {
        setState(() => _recordPhase = _RecordPhase.idle);
      }
    });
    _tts.setErrorHandler((_) {
      if (mounted && _recordPhase == _RecordPhase.speakingB) {
        setState(() => _recordPhase = _RecordPhase.idle);
      }
    });

    await _tts.speak(bText);
  }

  // ── Re-speak B line ────────────────────────────────────────────────────────

  Future<void> _replayBLine(String text) async {
    await _tts.stop();
    await _tts.speak(text);
  }

  // ── Start recording ────────────────────────────────────────────────────────

  Future<void> _startRecording() async {
    if (!_recorderReady || _recordPhase == _RecordPhase.recording) return;

    final status = await Permission.microphone.request();
    if (!mounted) return;
    if (!status.isGranted) { _showMicPermDialog(); return; }

    final dir = await getTemporaryDirectory();
    final path = '${dir.path}/conv_a${_lineIndex}_${DateTime.now().millisecondsSinceEpoch}.aac';
    _currentRecordingPath = path;

    await _recorder.startRecorder(toFile: path, codec: Codec.aacADTS);

    setState(() {
      _recordPhase = _RecordPhase.recording;
      _secondsLeft = _recordSeconds;
    });

    _arcCtrl.duration = const Duration(seconds: _recordSeconds);
    _arcCtrl.forward(from: 0);

    _countdownTimer?.cancel();
    _countdownTimer = Timer.periodic(const Duration(seconds: 1), (t) {
      if (!mounted) { t.cancel(); return; }
      setState(() => _secondsLeft--);
      if (_secondsLeft <= 0) { t.cancel(); _stopRecording(); }
    });
  }

  // ── Stop recording → move to playback phase ────────────────────────────────

  Future<void> _stopRecording() async {
    _countdownTimer?.cancel();
    _arcCtrl.stop();
    if (_recorderReady && _recorder.isRecording) {
      await _recorder.stopRecorder();
    }
    if (!mounted) return;

    final path = _currentRecordingPath;
    if (path == null || !File(path).existsSync()) {
      setState(() => _recordPhase = _RecordPhase.idle);
      return;
    }

    _pendingVoiceAnswer = VoiceAnswer(recordingPath: path);
    setState(() => _recordPhase = _RecordPhase.playback);
  }

  // ── Playback ───────────────────────────────────────────────────────────────

  Future<void> _togglePlayback() async {
    if (!_playerReady) return;
    final path = _pendingVoiceAnswer?.recordingPath;
    if (path == null) return;

    if (_isPlaying) {
      await _player.stopPlayer();
      setState(() => _isPlaying = false);
    } else {
      setState(() => _isPlaying = true);
      await _player.startPlayer(
        fromURI: path,
        codec: Codec.aacADTS,
        whenFinished: () {
          if (mounted) setState(() => _isPlaying = false);
        },
      );
    }
  }

  // ── Submit rating (stars = 0 means user skipped rating) ───────────────────

  Future<void> _submitRating(int stars) async {
    if (_pendingVoiceAnswer == null) return;

    // Stop any playback first
    if (_isPlaying) {
      await _player.stopPlayer();
      setState(() => _isPlaying = false);
    }

    _pendingVoiceAnswer!.starRating = stars;
    _totalAnswered++;
    // Only count toward average if user actually rated
    if (stars > 0) {
      _ratedAnswered++;
      _totalStars += stars;
    }

    setState(() {
      _messages.add(ChatMessage(
        text: stars > 0 ? '🎙 Voice answer — ${stars}⭐' : '🎙 Voice answer',
        type: MessageType.user,
        voiceAnswer: _pendingVoiceAnswer,
      ));
      _pendingVoiceAnswer = null;
      _waitingForUser = false;
      _lineIndex++;
    });
    _scrollToBottom();
    _advance();
  }

  // ── Skip line ──────────────────────────────────────────────────────────────

  void _skip() {
    if (!_waitingForUser || _finished) return;
    final expected = widget.scriptLines[_lineIndex].text;
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: AppTokens.bgCard,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(AppTokens.radiusMd)),
        title: const Text('Skip this line?',
            style: TextStyle(color: AppTokens.textPrimary, fontSize: 16, fontWeight: FontWeight.w700)),
        content: Text('"$expected"',
            style: const TextStyle(color: AppTokens.textSecondary, fontSize: 13, height: 1.5)),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Cancel', style: TextStyle(color: AppTokens.textMuted)),
          ),
          TextButton(
            onPressed: () {
              Navigator.pop(ctx);
              _cancelCurrentPhase();
              setState(() {
                _messages.add(ChatMessage(
                  text: '⏭ Skipped — the line was: "$expected"',
                  type: MessageType.coaching,
                ));
                _lineIndex++;
                _waitingForUser = false;
              });
              _advance();
            },
            child: const Text('Skip',
                style: TextStyle(color: AppTokens.danger, fontWeight: FontWeight.w700)),
          ),
        ],
      ),
    );
  }

  // ── Cancel any active phase ────────────────────────────────────────────────

  Future<void> _cancelCurrentPhase() async {
    _countdownTimer?.cancel();
    _arcCtrl.stop();
    await _tts.stop();
    if (_recorderReady && _recorder.isRecording) await _recorder.stopRecorder();
    if (_isPlaying) { await _player.stopPlayer(); }
    if (mounted) {
      setState(() {
        _recordPhase = _RecordPhase.idle;
        _isPlaying = false;
        _pendingVoiceAnswer = null;
      });
    }
  }

  // ── Restart ────────────────────────────────────────────────────────────────

  void _restart() {
    _cancelCurrentPhase();
    setState(() {
      _messages.clear();
      _lineIndex = 0;
      _waitingForUser = false;
      _finished = false;
      _loadingTranslation = false;
      _totalAnswered = 0;
      _ratedAnswered = 0;
      _totalStars = 0;
      _currentHint = null;
      _lastHint = null;
      _recordPhase = _RecordPhase.idle;
      _pendingVoiceAnswer = null;
    });
    _advance();
  }

  // ── Mic permission dialog ──────────────────────────────────────────────────

  void _showMicPermDialog() {
    showDialog(
      context: context,
      builder: (_) => AlertDialog(
        backgroundColor: AppTokens.bgCard,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(AppTokens.radiusMd)),
        title: const Text('Microphone required',
            style: TextStyle(color: AppTokens.textPrimary, fontSize: 16, fontWeight: FontWeight.w700)),
        content: const Text(
          'Speak mode records your voice answer. Please grant microphone access in Settings.',
          style: TextStyle(color: AppTokens.textSecondary, fontSize: 13),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: Text('Cancel', style: TextStyle(color: AppTokens.textMuted)),
          ),
          TextButton(
            onPressed: () { Navigator.pop(context); openAppSettings(); },
            child: Text('Open Settings', style: TextStyle(color: AppTokens.teal)),
          ),
        ],
      ),
    );
  }

  // ── Scroll ─────────────────────────────────────────────────────────────────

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

  // ── AI Discussion ──────────────────────────────────────────────────────────

  void _openDiscussion() {
    final lines = widget.scriptLines;
    final hasCurrentLine = _lineIndex < lines.length;
    final sentenceCtx = [
      'Script context around the current line:',
      for (int i = (_lineIndex - 1).clamp(0, lines.length - 1);
          i <= (_lineIndex + 1).clamp(0, lines.length - 1); i++)
        '${lines[i].role}: ${lines[i].text}',
    ].join('\n');

    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: AppTokens.bgCard,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(20))),
      builder: (ctx) => _DiscussionSheet(
        sentenceContext: sentenceCtx,
        exerciseType: 'conversation',
        correctAnswer: hasCurrentLine ? lines[_lineIndex].text : null,
      ),
    );
  }

  // ── Show script ────────────────────────────────────────────────────────────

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
              Row(
                children: [
                  Container(
                    padding: const EdgeInsets.all(6),
                    decoration: BoxDecoration(
                      color: AppTokens.teal.withOpacity(0.12),
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: const Icon(Icons.article_rounded, color: AppTokens.teal, size: 14),
                  ),
                  const SizedBox(width: 10),
                  const Text('Full Script',
                      style: TextStyle(fontWeight: FontWeight.w700, fontSize: 15, color: AppTokens.textPrimary)),
                  const Spacer(),
                  IconButton(
                    icon: const Icon(Icons.close_rounded, size: 18),
                    color: AppTokens.textSecondary,
                    onPressed: () => Navigator.pop(ctx),
                  ),
                ],
              ),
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
                      final prefix = (isA || isB) ? t.substring(0, 2) : '';
                      final content = (isA || isB) ? t.substring(2).trim() : t;
                      return Padding(
                        padding: const EdgeInsets.only(bottom: 8),
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            if (prefix.isNotEmpty)
                              Container(
                                margin: const EdgeInsets.only(right: 8, top: 1),
                                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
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
                                        color: isA ? AppTokens.accent : AppTokens.teal)),
                              ),
                            Expanded(
                              child: TappableWordText(
                                text: content,
                                style: const TextStyle(color: AppTokens.textPrimary, fontSize: 13, height: 1.6),
                              ),
                            ),
                          ],
                        ),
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
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(AppTokens.radiusSm)),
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

  // ── Build ──────────────────────────────────────────────────────────────────

  @override
  Widget build(BuildContext context) {
    final total = widget.scriptLines.length;
    final progress = total == 0 ? 0.0 : _lineIndex / total;
    // Average only over rated turns; null if none rated yet
    final avgStars = _ratedAnswered == 0
        ? null
        : (_totalStars / _ratedAnswered);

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
        title: Row(
          children: [
            Container(
              padding: const EdgeInsets.all(6),
              decoration: BoxDecoration(
                color: AppTokens.teal.withOpacity(0.12),
                borderRadius: BorderRadius.circular(8),
              ),
              child: const Icon(Icons.forum_rounded, color: AppTokens.teal, size: 14),
            ),
            const SizedBox(width: 10),
            const Text('Conversation',
                style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700, color: AppTokens.textPrimary)),
          ],
        ),
        actions: [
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
            onPressed: () => Navigator.push(
              context,
              MaterialPageRoute(builder: (_) => const DictionaryScreen()),
            ),
          ),
        ],
        bottom: const PreferredSize(
          preferredSize: Size.fromHeight(1),
          child: Divider(height: 1, color: AppTokens.border),
        ),
      ),

      body: Column(
        children: [
          // ── Progress + stats bar ──────────────────────────────────────
          Container(
            padding: const EdgeInsets.fromLTRB(14, 7, 14, 7),
            color: AppTokens.bgCard,
            child: Column(
              children: [
                Row(
                  children: [
                    _RoleBadge(label: 'You', role: 'A', color: AppTokens.accent),
                    const SizedBox(width: 5),
                    const Icon(Icons.swap_horiz, size: 12, color: AppTokens.textMuted),
                    const SizedBox(width: 5),
                    _RoleBadge(label: 'AI', role: 'B', color: AppTokens.teal),
                    const Spacer(),
                    if (avgStars != null) ...[
                      miniPill(
                        label: '${avgStars.toStringAsFixed(1)}⭐ avg',
                        color: avgStars >= 3.5 ? AppTokens.teal : AppTokens.danger,
                      ),
                      const SizedBox(width: 6),
                    ],
                    miniPill(label: '$_lineIndex / $total', color: AppTokens.textSecondary),
                  ],
                ),
                const SizedBox(height: 6),
                ClipRRect(
                  borderRadius: BorderRadius.circular(3),
                  child: LinearProgressIndicator(
                    value: progress,
                    minHeight: 4,
                    backgroundColor: AppTokens.bgElevated,
                    valueColor: const AlwaysStoppedAnimation<Color>(AppTokens.teal),
                  ),
                ),
              ],
            ),
          ),

          // ── Messages list ─────────────────────────────────────────────
          Expanded(
            child: ListView.builder(
              controller: _scrollController,
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
              itemCount: _messages.length + (_loadingTranslation ? 1 : 0),
              itemBuilder: (_, i) {
                if (i == _messages.length)
                  return _TypingBubble(label: 'Translating…');
                return _buildMessage(_messages[i]);
              },
            ),
          ),

          // ── Pinned hint bar ───────────────────────────────────────────
          if (!_finished && _waitingForUser)
            _PinnedHintBar(
              arabicText: _currentHint ?? '',
              germanText: _lineIndex < widget.scriptLines.length
                  ? widget.scriptLines[_lineIndex].text
                  : '',
            ),

          // ── Bottom area ───────────────────────────────────────────────
          if (!_finished) _buildBottomArea(),
          if (_finished) _buildFinishedBar(),
        ],
      ),
    );
  }

  // ── Message router ─────────────────────────────────────────────────────────

  Widget _buildMessage(ChatMessage msg) {
    switch (msg.type) {
      case MessageType.translationHint:
        return const SizedBox.shrink();
      case MessageType.coaching:
        return _CoachingBubble(text: msg.text);
      case MessageType.result:
        return const SizedBox.shrink();
      case MessageType.ai:
        return _AiBubble(
          text: msg.text,
          time: msg.time,
          onReplay: () => _replayBLine(msg.text),
        );
      case MessageType.user:
        return _VoiceAnswerBubble(
          voiceAnswer: msg.voiceAnswer!,
          time: msg.time,
          player: _player,
        );
    }
  }

  // ── Bottom area ────────────────────────────────────────────────────────────

  Widget _buildBottomArea() {
    return AnimatedSwitcher(
      duration: const Duration(milliseconds: 280),
      switchInCurve: Curves.easeOut,
      switchOutCurve: Curves.easeIn,
      child: _buildPhaseBar(),
    );
  }

  Widget _buildPhaseBar() {
    switch (_recordPhase) {
      case _RecordPhase.speakingB:
        return _BarSpeakingB(key: const ValueKey('speakingB'));

      case _RecordPhase.idle:
        return _BarIdle(
          key: const ValueKey('idle'),
          isActive: _waitingForUser,
          loadingTranslation: _loadingTranslation,
          onRecord: _waitingForUser && !_loadingTranslation ? _startRecording : null,
          onSkip: _waitingForUser ? _skip : null,
          onDiscuss: _openDiscussion,
        );

      case _RecordPhase.recording:
        return _BarRecording(
          key: const ValueKey('recording'),
          secondsLeft: _secondsLeft,
          totalSeconds: _recordSeconds,
          arcCtrl: _arcCtrl,
          onStop: _stopRecording,
          onSkip: _skip,
          onDiscuss: _openDiscussion,
        );

      case _RecordPhase.playback:
        return _BarPlayback(
          key: const ValueKey('playback'),
          isPlaying: _isPlaying,
          onTogglePlay: _togglePlayback,
          onReRecord: () {
            _pendingVoiceAnswer = null;
            setState(() => _recordPhase = _RecordPhase.idle);
          },
          onProceedToRate: () => setState(() => _recordPhase = _RecordPhase.rating),
          // Skip rating entirely — submit with 0 stars and move on
          onSkipRating: () => _submitRating(0),
          onSkip: _skip,
          onDiscuss: _openDiscussion,
        );

      case _RecordPhase.rating:
        return _BarRating(
          key: const ValueKey('rating'),
          isPlaying: _isPlaying,
          onTogglePlay: _togglePlayback,
          onRate: _submitRating,
          // Skip rating from the stars screen too
          onSkipRating: () => _submitRating(0),
        );
    }
  }

  // ── Finished bar ───────────────────────────────────────────────────────────

  Widget _buildFinishedBar() {
    final avg = _ratedAnswered == 0 ? null : _totalStars / _ratedAnswered;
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
                border: Border.all(color: AppTokens.teal.withOpacity(0.3)),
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
                          style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: AppTokens.teal)),
                      Text(
                        avg != null
                            ? '$_totalAnswered turns  ·  ${avg.toStringAsFixed(1)}⭐ avg'
                            : '$_totalAnswered turns',
                        style: const TextStyle(fontSize: 11, color: AppTokens.textSecondary),
                      ),
                    ],
                  ),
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
}

// ─────────────────────────────────────────────────────────────────────────────
// Bottom bar: TTS is speaking B
// ─────────────────────────────────────────────────────────────────────────────

class _BarSpeakingB extends StatelessWidget {
  const _BarSpeakingB({super.key});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.fromLTRB(20, 14, 20, 20),
      decoration: BoxDecoration(
        color: AppTokens.bgCard,
        border: Border(top: BorderSide(color: AppTokens.teal.withOpacity(0.4))),
      ),
      child: SafeArea(
        top: false,
        child: Row(
          children: [
            Container(
              width: 42,
              height: 42,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: AppTokens.teal.withOpacity(0.12),
                border: Border.all(color: AppTokens.teal.withOpacity(0.4)),
              ),
              child: const Icon(Icons.volume_up_rounded, color: AppTokens.teal, size: 20),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Text('Listen to B…',
                      style: TextStyle(color: AppTokens.teal, fontSize: 13, fontWeight: FontWeight.w700)),
                  const Text('Recording will be ready when B finishes speaking',
                      style: TextStyle(color: AppTokens.textMuted, fontSize: 11)),
                ],
              ),
            ),
            _Dot(delay: 0), const SizedBox(width: 4),
            _Dot(delay: 150), const SizedBox(width: 4),
            _Dot(delay: 300),
          ],
        ),
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Bottom bar: Idle — waiting for user to tap Record
// ─────────────────────────────────────────────────────────────────────────────

class _BarIdle extends StatelessWidget {
  const _BarIdle({
    super.key,
    required this.isActive,
    required this.loadingTranslation,
    required this.onRecord,
    required this.onSkip,
    required this.onDiscuss,
  });

  final bool isActive;
  final bool loadingTranslation;
  final VoidCallback? onRecord;
  final VoidCallback? onSkip;
  final VoidCallback onDiscuss;

  @override
  Widget build(BuildContext context) {
    return AnimatedContainer(
      duration: const Duration(milliseconds: 300),
      padding: const EdgeInsets.fromLTRB(8, 6, 12, 16),
      decoration: BoxDecoration(
        color: AppTokens.bgCard,
        border: Border(
          top: BorderSide(
            color: isActive ? AppTokens.danger.withOpacity(0.45) : AppTokens.border,
            width: isActive ? 1.5 : 1.0,
          ),
        ),
      ),
      child: SafeArea(
        top: false,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (isActive)
              Padding(
                padding: const EdgeInsets.only(left: 14, bottom: 6),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Container(width: 6, height: 6,
                        decoration: const BoxDecoration(color: AppTokens.danger, shape: BoxShape.circle)),
                    const SizedBox(width: 6),
                    const Text('Your turn 🎙',
                        style: TextStyle(fontSize: 11, fontWeight: FontWeight.w600, color: AppTokens.danger)),
                  ],
                ),
              ),
            Row(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                IconButton(
                  onPressed: onSkip,
                  icon: const Icon(Icons.skip_next_rounded),
                  color: AppTokens.textMuted,
                  tooltip: 'Skip this line',
                ),
                const SizedBox(width: 4),
                Expanded(
                  child: SizedBox(
                    height: 44,
                    child: ElevatedButton.icon(
                      onPressed: onRecord,
                      style: ElevatedButton.styleFrom(
                        backgroundColor: isActive ? AppTokens.danger.withOpacity(0.9) : AppTokens.bgElevated,
                        foregroundColor: isActive ? Colors.white : AppTokens.textMuted,
                        elevation: 0,
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(AppTokens.radiusMd)),
                      ),
                      icon: Icon(Icons.mic_rounded, size: 18, color: isActive ? Colors.white : AppTokens.textMuted),
                      label: Text(
                        loadingTranslation ? 'Loading hint…' : isActive ? 'Tap to record' : 'Wait for B…',
                        style: const TextStyle(fontWeight: FontWeight.w600),
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 6),
                _CircleBtn(
                  icon: Icons.chat_bubble_outline_rounded,
                  color: AppTokens.teal,
                  onPressed: onDiscuss,
                  tooltip: 'ناقش مع AI',
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Bottom bar: Recording in progress
// ─────────────────────────────────────────────────────────────────────────────

class _BarRecording extends StatelessWidget {
  const _BarRecording({
    super.key,
    required this.secondsLeft,
    required this.totalSeconds,
    required this.arcCtrl,
    required this.onStop,
    required this.onSkip,
    required this.onDiscuss,
  });

  final int secondsLeft;
  final int totalSeconds;
  final AnimationController arcCtrl;
  final VoidCallback onStop;
  final VoidCallback onSkip;
  final VoidCallback onDiscuss;

  @override
  Widget build(BuildContext context) {
    final progress = secondsLeft / totalSeconds;
    final arcColor = progress > 0.5
        ? AppTokens.teal
        : progress > 0.25
            ? AppTokens.gold
            : AppTokens.danger;

    return Container(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
      decoration: BoxDecoration(
        color: AppTokens.bgCard,
        border: Border(top: BorderSide(color: AppTokens.danger.withOpacity(0.5), width: 1.5)),
        boxShadow: [BoxShadow(color: AppTokens.danger.withOpacity(0.06), blurRadius: 12, offset: const Offset(0, -3))],
      ),
      child: SafeArea(
        top: false,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              children: [
                Container(width: 8, height: 8,
                    decoration: const BoxDecoration(color: AppTokens.danger, shape: BoxShape.circle)),
                const SizedBox(width: 6),
                const Text('Recording your answer 🎙',
                    style: TextStyle(color: AppTokens.danger, fontSize: 11, fontWeight: FontWeight.w700)),
                const Spacer(),
                SizedBox(
                  width: 36, height: 36,
                  child: Stack(
                    alignment: Alignment.center,
                    children: [
                      SizedBox.expand(child: CustomPaint(painter: _ArcPainter(progress: progress, color: arcColor))),
                      Text('$secondsLeft',
                          style: TextStyle(color: arcColor, fontSize: 11, fontWeight: FontWeight.w800)),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 10),
            Row(
              children: [
                IconButton(
                  onPressed: onSkip,
                  icon: const Icon(Icons.skip_next_rounded),
                  color: AppTokens.textMuted,
                  tooltip: 'Skip',
                  padding: EdgeInsets.zero,
                  constraints: const BoxConstraints(minWidth: 36, minHeight: 36),
                ),
                const SizedBox(width: 6),
                Expanded(
                  child: SizedBox(
                    height: 44,
                    child: ElevatedButton.icon(
                      onPressed: onStop,
                      style: ElevatedButton.styleFrom(
                        backgroundColor: AppTokens.bgElevated,
                        foregroundColor: AppTokens.textPrimary,
                        elevation: 0,
                        side: BorderSide(color: AppTokens.border),
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(AppTokens.radiusMd)),
                      ),
                      icon: const Icon(Icons.stop_circle_outlined, size: 18, color: AppTokens.danger),
                      label: const Text('Stop recording', style: TextStyle(fontWeight: FontWeight.w600)),
                    ),
                  ),
                ),
                const SizedBox(width: 6),
                _CircleBtn(
                  icon: Icons.chat_bubble_outline_rounded,
                  color: AppTokens.teal,
                  onPressed: onDiscuss,
                  tooltip: 'ناقش مع AI',
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Bottom bar: Playback — user can listen to their recording
// ─────────────────────────────────────────────────────────────────────────────

class _BarPlayback extends StatelessWidget {
  const _BarPlayback({
    super.key,
    required this.isPlaying,
    required this.onTogglePlay,
    required this.onReRecord,
    required this.onProceedToRate,
    required this.onSkipRating,   // ← new: jump straight to next question
    required this.onSkip,
    required this.onDiscuss,
  });

  final bool isPlaying;
  final VoidCallback onTogglePlay;
  final VoidCallback onReRecord;
  final VoidCallback onProceedToRate;
  final VoidCallback onSkipRating;
  final VoidCallback onSkip;
  final VoidCallback onDiscuss;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
      decoration: BoxDecoration(
        color: AppTokens.bgCard,
        border: Border(top: BorderSide(color: AppTokens.accent.withOpacity(0.5), width: 1.5)),
      ),
      child: SafeArea(
        top: false,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              children: [
                const Icon(Icons.check_circle_outline_rounded, size: 14, color: AppTokens.accent),
                const SizedBox(width: 6),
                const Expanded(
                  child: Text('Recording done! Listen back & rate yourself',
                      style: TextStyle(fontSize: 11, fontWeight: FontWeight.w600, color: AppTokens.accent)),
                ),
                // "Skip rating" text button in the header row
                GestureDetector(
                  onTap: onSkipRating,
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                    decoration: BoxDecoration(
                      color: AppTokens.bgElevated,
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(color: AppTokens.border),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: const [
                        Text('Next',
                            style: TextStyle(fontSize: 11, fontWeight: FontWeight.w600, color: AppTokens.textSecondary)),
                        SizedBox(width: 3),
                        Icon(Icons.arrow_forward_rounded, size: 12, color: AppTokens.textSecondary),
                      ],
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 10),
            Row(
              children: [
                // Re-record
                _CircleBtn(
                  icon: Icons.fiber_manual_record_rounded,
                  color: AppTokens.danger,
                  onPressed: onReRecord,
                  tooltip: 'Record again',
                ),
                const SizedBox(width: 8),
                // Play / Pause
                Expanded(
                  child: SizedBox(
                    height: 44,
                    child: ElevatedButton.icon(
                      onPressed: onTogglePlay,
                      style: ElevatedButton.styleFrom(
                        backgroundColor: AppTokens.accent.withOpacity(0.12),
                        foregroundColor: AppTokens.accent,
                        elevation: 0,
                        side: BorderSide(color: AppTokens.accent.withOpacity(0.4)),
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(AppTokens.radiusMd)),
                      ),
                      icon: Icon(
                        isPlaying ? Icons.pause_rounded : Icons.play_arrow_rounded,
                        size: 20, color: AppTokens.accent,
                      ),
                      label: Text(
                        isPlaying ? 'Pause' : 'Play my answer',
                        style: const TextStyle(fontWeight: FontWeight.w600),
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                // Rate (optional)
                SizedBox(
                  height: 44,
                  child: ElevatedButton(
                    onPressed: onProceedToRate,
                    style: ElevatedButton.styleFrom(
                      backgroundColor: AppTokens.teal,
                      foregroundColor: Colors.white,
                      elevation: 0,
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(AppTokens.radiusMd)),
                      padding: const EdgeInsets.symmetric(horizontal: 14),
                    ),
                    child: const Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(Icons.star_rounded, size: 16, color: Colors.white),
                        SizedBox(width: 4),
                        Text('Rate', style: TextStyle(fontWeight: FontWeight.w700)),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Bottom bar: Rating 1–5 stars
// ─────────────────────────────────────────────────────────────────────────────

class _BarRating extends StatefulWidget {
  const _BarRating({
    super.key,
    required this.isPlaying,
    required this.onTogglePlay,
    required this.onRate,
    required this.onSkipRating,   // ← new
  });

  final bool isPlaying;
  final VoidCallback onTogglePlay;
  final ValueChanged<int> onRate;
  final VoidCallback onSkipRating;

  @override
  State<_BarRating> createState() => _BarRatingState();
}

class _BarRatingState extends State<_BarRating> {
  int _hover = 0;

  static const _labels = ['Bad', 'Poor', 'OK', 'Good', 'Great!'];

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 18),
      decoration: BoxDecoration(
        color: AppTokens.bgCard,
        border: Border(top: BorderSide(color: AppTokens.gold.withOpacity(0.5), width: 1.5)),
        boxShadow: [BoxShadow(color: AppTokens.gold.withOpacity(0.06), blurRadius: 14, offset: const Offset(0, -3))],
      ),
      child: SafeArea(
        top: false,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            // Header row
            Row(
              children: [
                const Icon(Icons.star_rounded, size: 14, color: AppTokens.gold),
                const SizedBox(width: 6),
                const Expanded(
                  child: Text('How well did you do?',
                      style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: AppTokens.gold)),
                ),
                // Mini playback button
                GestureDetector(
                  onTap: widget.onTogglePlay,
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                    decoration: BoxDecoration(
                      color: AppTokens.accent.withOpacity(0.1),
                      borderRadius: BorderRadius.circular(16),
                      border: Border.all(color: AppTokens.accent.withOpacity(0.3)),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          widget.isPlaying ? Icons.pause_rounded : Icons.play_arrow_rounded,
                          size: 13, color: AppTokens.accent,
                        ),
                        const SizedBox(width: 4),
                        Text(
                          widget.isPlaying ? 'Pause' : 'Listen again',
                          style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w600, color: AppTokens.accent),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 14),
            // Star label
            if (_hover > 0)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Text(
                  _labels[_hover - 1],
                  style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: AppTokens.gold),
                ),
              )
            else
              const Padding(
                padding: EdgeInsets.only(bottom: 8),
                child: Text('Tap a star to rate, or skip',
                    style: TextStyle(fontSize: 12, color: AppTokens.textMuted)),
              ),
            // Stars row
            Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: List.generate(5, (i) {
                final star = i + 1;
                final filled = star <= _hover;
                return GestureDetector(
                  onTapDown: (_) => setState(() => _hover = star),
                  onTapUp: (_) => widget.onRate(star),
                  child: AnimatedContainer(
                    duration: const Duration(milliseconds: 120),
                    margin: const EdgeInsets.symmetric(horizontal: 6),
                    child: Icon(
                      filled ? Icons.star_rounded : Icons.star_outline_rounded,
                      size: 42,
                      color: filled ? AppTokens.gold : AppTokens.textMuted.withOpacity(0.4),
                    ),
                  ),
                );
              }),
            ),
            // ── Skip rating link ─────────────────────────────────────────
            const SizedBox(height: 12),
            GestureDetector(
              onTap: widget.onSkipRating,
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: const [
                  Text('Skip rating',
                      style: TextStyle(
                        fontSize: 12,
                        color: AppTokens.textMuted,
                        decoration: TextDecoration.underline,
                      )),
                  SizedBox(width: 4),
                  Icon(Icons.arrow_forward_rounded, size: 12, color: AppTokens.textMuted),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Arc Painter
// ─────────────────────────────────────────────────────────────────────────────

class _ArcPainter extends CustomPainter {
  final double progress;
  final Color color;
  _ArcPainter({required this.progress, required this.color});

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height / 2);
    final radius = size.width / 2 - 2;
    const stroke = 3.0;
    canvas.drawCircle(center, radius,
        Paint()..style = PaintingStyle.stroke..strokeWidth = stroke..color = AppTokens.border);
    canvas.drawArc(
      Rect.fromCircle(center: center, radius: radius),
      -math.pi / 2, 2 * math.pi * progress, false,
      Paint()..style = PaintingStyle.stroke..strokeWidth = stroke..strokeCap = StrokeCap.round..color = color,
    );
  }

  @override
  bool shouldRepaint(_ArcPainter old) => old.progress != progress || old.color != color;
}

// ─────────────────────────────────────────────────────────────────────────────
// Message bubbles
// ─────────────────────────────────────────────────────────────────────────────

class _AiBubble extends StatelessWidget {
  const _AiBubble({required this.text, required this.time, required this.onReplay});
  final String text;
  final DateTime time;
  final VoidCallback onReplay;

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
            child: const Text('B', style: TextStyle(color: AppTokens.teal, fontSize: 11, fontWeight: FontWeight.bold)),
          ),
          const SizedBox(width: 8),
          Flexible(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Container(
                  padding: const EdgeInsets.fromLTRB(14, 10, 8, 10),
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
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: [
                      Expanded(
                        child: TappableWordText(
                          text: text,
                          style: const TextStyle(color: AppTokens.textPrimary, fontSize: 15, height: 1.4),
                        ),
                      ),
                      const SizedBox(width: 6),
                      GestureDetector(
                        onTap: onReplay,
                        child: Container(
                          width: 30, height: 30,
                          decoration: BoxDecoration(
                            color: AppTokens.teal.withOpacity(0.1),
                            shape: BoxShape.circle,
                            border: Border.all(color: AppTokens.teal.withOpacity(0.3)),
                          ),
                          child: const Icon(Icons.volume_up_rounded, size: 15, color: AppTokens.teal),
                        ),
                      ),
                    ],
                  ),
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

class _VoiceAnswerBubble extends StatefulWidget {
  const _VoiceAnswerBubble({
    required this.voiceAnswer,
    required this.time,
    required this.player,
  });
  final VoiceAnswer voiceAnswer;
  final DateTime time;
  final FlutterSoundPlayer player;

  @override
  State<_VoiceAnswerBubble> createState() => _VoiceAnswerBubbleState();
}

class _VoiceAnswerBubbleState extends State<_VoiceAnswerBubble> {
  bool _playing = false;

  Future<void> _toggle() async {
    if (_playing) {
      await widget.player.stopPlayer();
      setState(() => _playing = false);
    } else {
      setState(() => _playing = true);
      await widget.player.startPlayer(
        fromURI: widget.voiceAnswer.recordingPath,
        codec: Codec.aacADTS,
        whenFinished: () { if (mounted) setState(() => _playing = false); },
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final stars = widget.voiceAnswer.starRating;
    // stars == 0 means unrated/skipped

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
                      topLeft: Radius.circular(18),
                      topRight: Radius.circular(18),
                      bottomLeft: Radius.circular(18),
                      bottomRight: Radius.circular(4),
                    ),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      GestureDetector(
                        onTap: _toggle,
                        child: Container(
                          width: 30, height: 30,
                          decoration: BoxDecoration(
                            color: Colors.white.withOpacity(0.2),
                            shape: BoxShape.circle,
                          ),
                          child: Icon(
                            _playing ? Icons.pause_rounded : Icons.play_arrow_rounded,
                            size: 16, color: Colors.white,
                          ),
                        ),
                      ),
                      const SizedBox(width: 10),
                      Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const Text('Voice answer',
                              style: TextStyle(color: Colors.white, fontSize: 13, fontWeight: FontWeight.w600)),
                          const SizedBox(height: 3),
                          if (stars > 0)
                            Row(
                              children: [
                                for (int i = 1; i <= 5; i++)
                                  Icon(
                                    i <= stars ? Icons.star_rounded : Icons.star_outline_rounded,
                                    size: 13,
                                    color: i <= stars ? Colors.white : Colors.white.withOpacity(0.4),
                                  ),
                                const SizedBox(width: 4),
                                Text('$stars / 5',
                                    style: const TextStyle(color: Colors.white70, fontSize: 10)),
                              ],
                            )
                          else
                            const Text('not rated',
                                style: TextStyle(color: Colors.white60, fontSize: 10)),
                        ],
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 2),
                Text(_fmt(widget.time), style: const TextStyle(fontSize: 10, color: AppTokens.textMuted)),
              ],
            ),
          ),
          const SizedBox(width: 8),
          CircleAvatar(
            radius: 15,
            backgroundColor: AppTokens.accent.withOpacity(0.2),
            child: const Text('A', style: TextStyle(color: AppTokens.accent, fontSize: 11, fontWeight: FontWeight.bold)),
          ),
        ],
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Pinned hint bar
// ─────────────────────────────────────────────────────────────────────────────

class _PinnedHintBar extends StatefulWidget {
  const _PinnedHintBar({required this.germanText, required this.arabicText});
  final String germanText;
  final String arabicText;

  @override
  State<_PinnedHintBar> createState() => _PinnedHintBarState();
}

class _PinnedHintBarState extends State<_PinnedHintBar> with TickerProviderStateMixin {
  bool _tipOpen = false;
  bool _arabicOpen = false;
  late final AnimationController _tipCtrl;
  late final AnimationController _arabicCtrl;
  late final Animation<double> _tipAnim;
  late final Animation<double> _arabicAnim;

  @override
  void initState() {
    super.initState();
    _tipCtrl = AnimationController(vsync: this, duration: const Duration(milliseconds: 220));
    _arabicCtrl = AnimationController(vsync: this, duration: const Duration(milliseconds: 220));
    _tipAnim = CurvedAnimation(parent: _tipCtrl, curve: Curves.easeInOut);
    _arabicAnim = CurvedAnimation(parent: _arabicCtrl, curve: Curves.easeInOut);
  }

  @override
  void didUpdateWidget(_PinnedHintBar old) {
    super.didUpdateWidget(old);
    if (old.germanText != widget.germanText) {
      _tipCtrl.reverse(); _arabicCtrl.reverse();
      setState(() { _tipOpen = false; _arabicOpen = false; });
    }
  }

  @override
  void dispose() { _tipCtrl.dispose(); _arabicCtrl.dispose(); super.dispose(); }

  void _toggleTip() {
    setState(() => _tipOpen = !_tipOpen);
    _tipOpen ? _tipCtrl.forward() : _tipCtrl.reverse();
  }

  void _toggleArabic() {
    setState(() => _arabicOpen = !_arabicOpen);
    _arabicOpen ? _arabicCtrl.forward() : _arabicCtrl.reverse();
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: BoxDecoration(
        color: AppTokens.gold.withOpacity(0.06),
        border: Border(
          top: BorderSide(color: AppTokens.gold.withOpacity(0.30)),
          bottom: BorderSide(color: AppTokens.gold.withOpacity(0.15)),
        ),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          IntrinsicHeight(
            child: Row(
              children: [
                Expanded(
                  child: _HintToggleBtn(
                    icon: Icons.lightbulb_outline_rounded,
                    label: 'Tip',
                    active: _tipOpen,
                    color: AppTokens.gold,
                    onTap: _toggleTip,
                    borderRight: true,
                  ),
                ),
                Expanded(
                  child: _HintToggleBtn(
                    icon: Icons.translate_rounded,
                    label: 'ترجمة',
                    active: _arabicOpen,
                    color: AppTokens.teal,
                    onTap: widget.arabicText.isNotEmpty ? _toggleArabic : null,
                    borderRight: false,
                  ),
                ),
              ],
            ),
          ),
          SizeTransition(
            sizeFactor: _tipAnim,
            child: Container(
              width: double.infinity,
              padding: const EdgeInsets.fromLTRB(14, 10, 14, 12),
              decoration: BoxDecoration(
                color: AppTokens.gold.withOpacity(0.07),
                border: Border(top: BorderSide(color: AppTokens.gold.withOpacity(0.20))),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('What to say:',
                      style: TextStyle(fontSize: 10, fontWeight: FontWeight.w600, color: AppTokens.gold.withOpacity(0.8))),
                  const SizedBox(height: 6),
                  TappableWordText(
                    text: widget.germanText,
                    style: const TextStyle(color: AppTokens.textPrimary, fontSize: 15, height: 1.5, fontWeight: FontWeight.w500),
                  ),
                  const SizedBox(height: 4),
                  Text('💡 Long-press any word to save it',
                      style: TextStyle(fontSize: 10, color: AppTokens.textMuted)),
                ],
              ),
            ),
          ),
          SizeTransition(
            sizeFactor: _arabicAnim,
            child: Container(
              width: double.infinity,
              padding: const EdgeInsets.fromLTRB(14, 10, 14, 12),
              decoration: BoxDecoration(
                color: AppTokens.teal.withOpacity(0.06),
                border: Border(top: BorderSide(color: AppTokens.teal.withOpacity(0.20))),
              ),
              child: Directionality(
                textDirection: TextDirection.rtl,
                child: TappableWordText(
                  text: widget.arabicText,
                  style: const TextStyle(color: AppTokens.textPrimary, fontSize: 15, height: 1.55, fontWeight: FontWeight.w500),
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

class _HintToggleBtn extends StatelessWidget {
  const _HintToggleBtn({
    required this.icon, required this.label, required this.active,
    required this.color, required this.onTap, required this.borderRight,
  });
  final IconData icon;
  final String label;
  final bool active;
  final Color color;
  final VoidCallback? onTap;
  final bool borderRight;

  @override
  Widget build(BuildContext context) {
    final disabled = onTap == null;
    return ExcludeFocusTraversal(
      child: GestureDetector(
        onTapDown: disabled ? null : (_) => onTap?.call(),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 180),
          padding: const EdgeInsets.symmetric(vertical: 9),
          decoration: BoxDecoration(
            color: active ? color.withOpacity(0.12) : Colors.transparent,
            border: borderRight ? Border(right: BorderSide(color: AppTokens.border)) : null,
          ),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(icon, size: 13, color: disabled ? color.withOpacity(0.3) : active ? color : color.withOpacity(0.6)),
              const SizedBox(width: 6),
              Text(label, style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600,
                  color: disabled ? color.withOpacity(0.3) : active ? color : color.withOpacity(0.6))),
              const SizedBox(width: 4),
              AnimatedRotation(
                turns: active ? 0.5 : 0,
                duration: const Duration(milliseconds: 200),
                child: Icon(Icons.keyboard_arrow_down_rounded, size: 14,
                    color: disabled ? color.withOpacity(0.2) : active ? color : color.withOpacity(0.4)),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Discussion Sheet
// ─────────────────────────────────────────────────────────────────────────────

class _DiscussionSheet extends StatelessWidget {
  const _DiscussionSheet({required this.sentenceContext, required this.exerciseType, this.correctAnswer});
  final String sentenceContext;
  final String exerciseType;
  final String? correctAnswer;

  @override
  Widget build(BuildContext context) {
    final keyboardHeight = MediaQuery.of(context).viewInsets.bottom;
    return Padding(
      padding: EdgeInsets.only(bottom: keyboardHeight),
      child: SizedBox(
        height: MediaQuery.of(context).size.height * 0.60,
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 10),
              child: Container(width: 36, height: 4,
                  decoration: BoxDecoration(color: AppTokens.border, borderRadius: BorderRadius.circular(2))),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 8, 10),
              child: Row(
                children: [
                  Container(
                    padding: const EdgeInsets.all(6),
                    decoration: BoxDecoration(color: AppTokens.teal.withOpacity(0.12), borderRadius: BorderRadius.circular(8)),
                    child: const Icon(Icons.chat_bubble_outline_rounded, color: AppTokens.teal, size: 14),
                  ),
                  const SizedBox(width: 10),
                  const Text('ناقش مع AI',
                      style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700, color: AppTokens.textPrimary)),
                  const Spacer(),
                  IconButton(
                    icon: const Icon(Icons.close_rounded, size: 18),
                    color: AppTokens.textSecondary,
                    onPressed: () => Navigator.pop(context),
                    padding: EdgeInsets.zero,
                    constraints: const BoxConstraints(),
                  ),
                ],
              ),
            ),
            const Divider(height: 1, color: AppTokens.border),
            Expanded(
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 14),
                child: _InlineDiscussionPanel(
                  sentenceContext: sentenceContext,
                  exerciseType: exerciseType,
                  correctAnswer: correctAnswer,
                  userAnswer: null,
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
// Inline Discussion Panel
// ─────────────────────────────────────────────────────────────────────────────

class _InlineDiscussionPanel extends StatefulWidget {
  const _InlineDiscussionPanel({
    required this.sentenceContext,
    required this.exerciseType,
    this.correctAnswer,
    this.userAnswer,
  });
  final String sentenceContext;
  final String exerciseType;
  final String? correctAnswer;
  final String? userAnswer;

  @override
  State<_InlineDiscussionPanel> createState() => _InlineDiscussionPanelState();
}

class _InlineDiscussionPanelState extends State<_InlineDiscussionPanel> {
  bool _aiIsTyping = false;
  final List<_DiscMsg> _messages = [];
  final TextEditingController _input = TextEditingController();
  final ScrollController _scroll = ScrollController();
  final FocusNode _focusNode = FocusNode();

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _focusNode.requestFocus());
  }

  @override
  void dispose() { _input.dispose(); _scroll.dispose(); _focusNode.dispose(); super.dispose(); }

  Future<void> _send() async {
    final text = _input.text.trim();
    if (text.isEmpty || _aiIsTyping) return;
    _input.clear();
    setState(() { _messages.add(_DiscMsg(isUser: true, text: text)); _aiIsTyping = true; });
    _scrollToBottom();

    final history = _messages.map((m) => '${m.isUser ? "الطالب" : "المدرس"}: ${m.text}').join('\n');
    final lang = AppConfig.learningLang;
    final langWord = lang == 'en' ? 'الإنجليزية' : 'الألمانية';

    try {
      final reply = await AiService.ask('''
${_buildSystemPrompt()}

─── سجل المحادثة ───
$history

─── سؤال الطالب الجديد ───
الطالب: $text

رد بجملة أو جملتين بالعامية المصرية — بسيط وودي زي واتساب، من غير شرح طويل أو نقط.
استخدم مصطلحات $langWord بالحروف الأصلية لو لزم.
''');
      _addAi(reply.trim());
    } catch (_) {
      _addAi('معلش، حصل مشكلة. حاول تاني. 🙏');
    } finally {
      if (mounted) setState(() => _aiIsTyping = false);
    }
  }

  String _buildSystemPrompt() {
    final lang = AppConfig.learningLang;
    final isGerman = lang == 'de';
    final languageLine = isGerman
        ? 'الطالب بيتعلم ألماني. شرح القواعد بالعامية المصرية وبالألماني لو لزم.'
        : 'الطالب بيتعلم إنجليزي. شرح القواعد بالعامية المصرية وبالإنجليزي لو لزم.';
    return '''
أنت صاحب بيساعد طالب مصري — مش محاضر أكاديمي.
$languageLine
بتكلمه بالعامية المصرية زي ما بتكلم صاحبك. جملة أو جملتين بالكتير، من غير قوائم أو شرح طويل.

─── سياق التمرين ───
نوع التمرين : ${widget.exerciseType}
${widget.sentenceContext}
${widget.correctAnswer != null ? 'السطر الحالي: ${widget.correctAnswer}' : ''}
${widget.userAnswer != null ? 'إجابة الطالب: ${widget.userAnswer}' : '(لسه مجاوبش)'}
''';
  }

  void _addAi(String text) {
    if (!mounted) return;
    setState(() => _messages.add(_DiscMsg(isUser: false, text: text)));
    _scrollToBottom();
  }

  void _scrollToBottom() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_scroll.hasClients) {
        _scroll.animateTo(_scroll.position.maxScrollExtent,
            duration: const Duration(milliseconds: 300), curve: Curves.easeOut);
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        Expanded(
          child: ListView.builder(
            controller: _scroll,
            padding: const EdgeInsets.symmetric(vertical: 12),
            itemCount: _messages.length + (_aiIsTyping ? 1 : 0),
            itemBuilder: (_, i) {
              if (_aiIsTyping && i == _messages.length) return const _DiscTypingBubble();
              return _DiscBubble(msg: _messages[i]);
            },
          ),
        ),
        const Divider(height: 1, color: AppTokens.border),
        Padding(
          padding: const EdgeInsets.fromLTRB(0, 8, 0, 4),
          child: Row(
            children: [
              Expanded(
                child: TextField(
                  controller: _input,
                  focusNode: _focusNode,
                  enabled: !_aiIsTyping,
                  onSubmitted: (_) => _send(),
                  textInputAction: TextInputAction.send,
                  style: const TextStyle(fontSize: 13, color: AppTokens.textPrimary),
                  decoration: InputDecoration(
                    hintText: 'اسأل عن القاعدة أو الجملة…',
                    hintStyle: const TextStyle(fontSize: 13, color: AppTokens.textMuted),
                    filled: true,
                    fillColor: AppTokens.bgElevated,
                    contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                    border: OutlineInputBorder(borderRadius: BorderRadius.circular(22), borderSide: const BorderSide(color: AppTokens.border)),
                    enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(22), borderSide: const BorderSide(color: AppTokens.border)),
                    focusedBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(22), borderSide: BorderSide(color: AppTokens.teal.withOpacity(0.6))),
                  ),
                ),
              ),
              const SizedBox(width: 6),
              AnimatedContainer(
                duration: const Duration(milliseconds: 150),
                decoration: BoxDecoration(
                  color: _aiIsTyping ? AppTokens.teal.withOpacity(0.3) : AppTokens.teal,
                  shape: BoxShape.circle,
                ),
                child: IconButton(
                  onPressed: _aiIsTyping ? null : _send,
                  icon: const Icon(Icons.send_rounded, size: 17),
                  color: Colors.white,
                  padding: const EdgeInsets.all(10),
                  constraints: const BoxConstraints(minWidth: 40, minHeight: 40),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _DiscMsg {
  final bool isUser;
  final String text;
  const _DiscMsg({required this.isUser, required this.text});
}

class _DiscBubble extends StatelessWidget {
  const _DiscBubble({required this.msg});
  final _DiscMsg msg;

  @override
  Widget build(BuildContext context) {
    final isUser = msg.isUser;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        mainAxisAlignment: isUser ? MainAxisAlignment.end : MainAxisAlignment.start,
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          if (!isUser) ...[
            CircleAvatar(radius: 13, backgroundColor: AppTokens.teal.withOpacity(0.15),
                child: const Icon(Icons.auto_awesome_rounded, size: 12, color: AppTokens.teal)),
            const SizedBox(width: 6),
          ],
          Flexible(
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
              decoration: BoxDecoration(
                color: isUser ? AppTokens.teal.withOpacity(0.14) : AppTokens.bgSurface,
                borderRadius: BorderRadius.only(
                  topLeft: const Radius.circular(14),
                  topRight: const Radius.circular(14),
                  bottomLeft: Radius.circular(isUser ? 14 : 3),
                  bottomRight: Radius.circular(isUser ? 3 : 14),
                ),
                border: Border.all(color: isUser ? AppTokens.teal.withOpacity(0.25) : AppTokens.border),
              ),
              child: Directionality(
                textDirection: isUser ? TextDirection.ltr : TextDirection.rtl,
                child: Text(msg.text,
                    style: TextStyle(fontSize: 13, height: 1.55, color: isUser ? AppTokens.teal : AppTokens.textPrimary),
                    textAlign: isUser ? TextAlign.left : TextAlign.right),
              ),
            ),
          ),
          if (isUser) ...[
            const SizedBox(width: 6),
            CircleAvatar(radius: 13, backgroundColor: AppTokens.accent.withOpacity(0.18),
                child: const Text('A', style: TextStyle(color: AppTokens.accent, fontSize: 10, fontWeight: FontWeight.bold))),
          ],
        ],
      ),
    );
  }
}

class _DiscTypingBubble extends StatefulWidget {
  const _DiscTypingBubble();
  @override
  State<_DiscTypingBubble> createState() => _DiscTypingBubbleState();
}

class _DiscTypingBubbleState extends State<_DiscTypingBubble> with SingleTickerProviderStateMixin {
  late final AnimationController _ctrl;
  @override
  void initState() { super.initState(); _ctrl = AnimationController(vsync: this, duration: const Duration(milliseconds: 900))..repeat(); }
  @override
  void dispose() { _ctrl.dispose(); super.dispose(); }

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        children: [
          CircleAvatar(radius: 13, backgroundColor: AppTokens.teal.withOpacity(0.15),
              child: const Icon(Icons.auto_awesome_rounded, size: 12, color: AppTokens.teal)),
          const SizedBox(width: 6),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
            decoration: BoxDecoration(
              color: AppTokens.bgSurface,
              borderRadius: const BorderRadius.only(
                topLeft: Radius.circular(14), topRight: Radius.circular(14),
                bottomRight: Radius.circular(14), bottomLeft: Radius.circular(3),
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
                      child: Container(width: 6, height: 6,
                          decoration: const BoxDecoration(color: AppTokens.teal, shape: BoxShape.circle)),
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
// Coaching bubble
// ─────────────────────────────────────────────────────────────────────────────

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

// ─────────────────────────────────────────────────────────────────────────────
// Typing indicator
// ─────────────────────────────────────────────────────────────────────────────

class _TypingBubble extends StatelessWidget {
  const _TypingBubble({required this.label});
  final String label;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Row(
        children: [
          CircleAvatar(radius: 15, backgroundColor: AppTokens.teal.withOpacity(0.2),
              child: const Text('B', style: TextStyle(color: AppTokens.teal, fontSize: 11, fontWeight: FontWeight.bold))),
          const SizedBox(width: 8),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
            decoration: BoxDecoration(
              color: AppTokens.bgCard,
              border: Border.all(color: AppTokens.border),
              borderRadius: const BorderRadius.only(
                topLeft: Radius.circular(18), topRight: Radius.circular(18),
                bottomRight: Radius.circular(18), bottomLeft: Radius.circular(4),
              ),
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
      child: Container(width: 7, height: 7,
          decoration: const BoxDecoration(color: AppTokens.textMuted, shape: BoxShape.circle)),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Role badge + mini pill
// ─────────────────────────────────────────────────────────────────────────────

class _RoleBadge extends StatelessWidget {
  const _RoleBadge({required this.label, required this.role, required this.color});
  final String label, role;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        CircleAvatar(radius: 9, backgroundColor: color.withOpacity(0.18),
            child: Text(role, style: TextStyle(color: color, fontSize: 9, fontWeight: FontWeight.bold))),
        const SizedBox(width: 4),
        Text(label, style: TextStyle(fontSize: 11, color: color, fontWeight: FontWeight.w600)),
      ],
    );
  }
}

class miniPill extends StatelessWidget {
  const miniPill({required this.label, required this.color});
  final String label;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
      decoration: BoxDecoration(color: color.withOpacity(0.10), borderRadius: BorderRadius.circular(10)),
      child: Text(label, style: TextStyle(fontSize: 9, fontWeight: FontWeight.w700, color: color)),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Circle button
// ─────────────────────────────────────────────────────────────────────────────

class _CircleBtn extends StatelessWidget {
  const _CircleBtn({
    required this.icon, required this.color, required this.onPressed,
    this.tooltip = '', this.filled = false,
  });
  final IconData icon;
  final Color color;
  final VoidCallback? onPressed;
  final String tooltip;
  final bool filled;

  @override
  Widget build(BuildContext context) {
    final disabled = onPressed == null;
    final fg = filled ? Colors.white : disabled ? color.withOpacity(0.3) : color;
    final bg = filled
        ? (disabled ? AppTokens.bgElevated : color)
        : color.withOpacity(disabled ? 0.0 : 0.10);
    final borderColor = filled
        ? Colors.transparent
        : disabled ? Colors.transparent : color.withOpacity(0.35);

    return Tooltip(
      message: tooltip,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 180),
        width: 42, height: 42,
        decoration: BoxDecoration(color: bg, shape: BoxShape.circle, border: Border.all(color: borderColor)),
        child: Material(
          color: Colors.transparent,
          shape: const CircleBorder(),
          child: ExcludeFocusTraversal(
            child: InkWell(
              onTapDown: disabled ? null : (_) => onPressed?.call(),
              child: Icon(icon, size: 18, color: fg),
            ),
          ),
        ),
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Helper
// ─────────────────────────────────────────────────────────────────────────────

String _fmt(DateTime t) =>
    '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}';
