// ─────────────────────────────────────────────────────────────────────────────
// shadowing_full_phrase_screen.dart
//
// Full-screen shadowing page for the COMPLETE phrase (not sentence-by-sentence).
// Three modes:
//   1. listenFirst      → TTS plays first, then user records manually (hold mic)
//   2. recordDirect     → User records straight away (no TTS intro)
//   3. listenAndRecord  → TTS plays AND recording starts simultaneously (Versant-style)
//
// Changes vs original:
//   • _WordChipGrid auto-scrolls to keep the currently-highlighted word visible.
//   • The phrase is split into sentences (on . ? !) rendered as separate visual
//     sections inside a scrollable column — each section scrolls into view when
//     its first word is spoken.
// ─────────────────────────────────────────────────────────────────────────────

import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_sound/flutter_sound.dart';
import 'package:flutter_tts/flutter_tts.dart';
import 'package:just_audio/just_audio.dart' as just_audio;
import 'package:path_provider/path_provider.dart';
import 'package:permission_handler/permission_handler.dart';
import 'dart:async' show unawaited;
import 'package:ramotrainer/study_tracker_screen.dart';

import 'consts.dart'; // AppTokens

// ─────────────────────────────────────────────────────────────────────────────
// Constants
// ─────────────────────────────────────────────────────────────────────────────

const _kWaveBarCount = 40;
const _kAmplitudePollMs = 60;
const _kVoiceThresholdDb = -28.0;
const _kSilenceThresholdDb = -50.0;

// ─────────────────────────────────────────────────────────────────────────────
// Enums
// ─────────────────────────────────────────────────────────────────────────────

enum _ShadowMode {
  /// User listens to TTS first, then records manually (hold-mic)
  listenFirst,

  /// User records straight away (no TTS intro)
  recordDirect,

  /// TTS plays AND recording starts simultaneously — Versant-style
  listenAndRecord,
}

enum _Phase { idle, speaking, ready, recording, processing, playback, done }

// ─────────────────────────────────────────────────────────────────────────────
// Entry point — public widget
// ─────────────────────────────────────────────────────────────────────────────

class ShadowingFullPhraseScreen extends StatefulWidget {
  const ShadowingFullPhraseScreen({
    super.key,
    required this.phrase,
    this.langCode = 'de',
  });

  final String phrase;
  final String langCode;

  @override
  State<ShadowingFullPhraseScreen> createState() =>
      _ShadowingFullPhraseScreenState();
}

class _ShadowingFullPhraseScreenState extends State<ShadowingFullPhraseScreen>
    with TickerProviderStateMixin {
  // ── Services ──────────────────────────────────────────────────────────────
  final FlutterTts _tts = FlutterTts();
  final FlutterSoundRecorder _recorder = FlutterSoundRecorder();
  final just_audio.AudioPlayer _player = just_audio.AudioPlayer();
  StreamSubscription<just_audio.PlayerState>? _playerSub;
  StreamSubscription<RecordingDisposition>? _recorderSub;
  bool _recorderReady = false;

  // ── Mode & Phase ──────────────────────────────────────────────────────────
  _ShadowMode? _mode; // null → show mode picker
  _Phase _phase = _Phase.idle;

  // ── Recording ─────────────────────────────────────────────────────────────
  String? _recordingPath;
  bool _ttsIsReplay = false;

  // ── listenAndRecord specific ───────────────────────────────────────────────
  /// Tracks whether we're currently in the simultaneous TTS+record flow
  bool _isListenAndRecordActive = false;

  // ── Waveform / amplitude ──────────────────────────────────────────────────
  Timer? _ampTimer;
  double _currentDb = _kSilenceThresholdDb;
  final List<double> _waveHistory = List.filled(_kWaveBarCount, 0.0);
  bool _voiceDetected = false;
  bool _everHadVoice = false;

  // ── Animations ────────────────────────────────────────────────────────────
  late AnimationController _ringCtrl;
  late Animation<double> _ringAnim;
  late AnimationController _scaleCtrl;
  late Animation<double> _scaleAnim;
  late AnimationController _fadeCtrl;
  late Animation<double> _fadeAnim;

  // ── Multiple rounds tracking ──────────────────────────────────────────────
  int _roundCount = 0;
  DateTime? _sessionStart;

  // ── Word-by-word TTS highlight ────────────────────────────────────────────
  /// Flat list of every token (word + trailing punctuation) in the phrase.
  /// Built once in initState and reused across replays.
  late final List<_WordToken> _tokens;

  /// Sentences — each is a contiguous slice of [_tokens].
  late final List<_Sentence> _sentences;

  /// Index into [_tokens] of the word currently being spoken (-1 = none).
  int _highlightedWordIndex = -1;

  // ─────────────────────────────────────────────────────────────────────────
  @override
  void initState() {
    super.initState();

    _ringCtrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1200),
    )..repeat();
    _ringAnim = CurvedAnimation(parent: _ringCtrl, curve: Curves.easeOut);

    _scaleCtrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 120),
    );
    _scaleAnim = Tween<double>(begin: 1.0, end: 0.91).animate(
      CurvedAnimation(parent: _scaleCtrl, curve: Curves.easeInOut),
    );

    _fadeCtrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 400),
    )..forward();
    _fadeAnim = CurvedAnimation(parent: _fadeCtrl, curve: Curves.easeOut);

    // Tokenise the phrase once, then group into sentences
    _tokens = _WordToken.tokenise(widget.phrase);
    _sentences = _Sentence.fromTokens(_tokens);
_sessionStart = DateTime.now();
    _initTts();
    _initRecorder();
    StudyLog.start(type: SessionType.shadowing, subtitle: widget.phrase);
  }

  Future<void> _initTts() async {
    final lang = widget.langCode == 'en' ? 'en-US' : 'de-DE';
    await _tts.setLanguage(lang);
    await _tts.setSpeechRate(0.42);
    await _tts.setVolume(1.0);
    await _tts.setPitch(1.0);

    // Word-by-word highlight: flutter_tts fires this with the char offset of
    // the word currently being spoken.
    _tts.setProgressHandler(
      (String text, int startOffset, int endOffset, String word) {
        if (!mounted) return;
        // Find the token whose source offset matches
        final idx = _tokens.indexWhere(
          (t) => t.start <= startOffset && startOffset < t.end,
        );
        if (idx != _highlightedWordIndex) {
          setState(() => _highlightedWordIndex = idx);
        }
      },
    );

    _tts.setCompletionHandler(() {
      if (!mounted) return;
      if (mounted) setState(() => _highlightedWordIndex = -1);
      if (_phase != _Phase.speaking) return;

      if (_isListenAndRecordActive) {
        return;
      }

      if (_ttsIsReplay) {
        setState(() => _phase = _Phase.done);
      } else {
        setState(() => _phase = _Phase.ready);
        HapticFeedback.mediumImpact();
      }
    });

    _tts.setCancelHandler(() {
      if (mounted) setState(() => _highlightedWordIndex = -1);
    });
  }

  Future<void> _initRecorder() async {
    await _recorder.openRecorder();
    await _recorder.setSubscriptionDuration(
      const Duration(milliseconds: _kAmplitudePollMs),
    );
    _recorderReady = true;
  }

  @override
  void dispose() {
    unawaited(StudyLog.end());
    _stopAmplitudePolling();
    _tts.stop();
    _playerSub?.cancel();
    _recorderSub?.cancel();
    if (_recorderReady) _recorder.closeRecorder();
    _player.stop();
    _player.dispose();
    _ringCtrl.dispose();
    _scaleCtrl.dispose();
    _fadeCtrl.dispose();
    super.dispose();
  }

  // ─────────────────────────────────────────────────────────────────────────
  // Mode selection
  // ─────────────────────────────────────────────────────────────────────────

  Future<void> _selectMode(_ShadowMode mode) async {
    setState(() => _mode = mode);

    if (mode == _ShadowMode.listenFirst) {
      await _startListening();
    } else if (mode == _ShadowMode.listenAndRecord) {
      final status = await Permission.microphone.request();
      if (!mounted) return;
      if (!status.isGranted) {
        _snack('يلزم الإذن باستخدام الميكروفون');
        setState(() => _mode = null);
        return;
      }
      await _startListenAndRecord();
    } else {
      // recordDirect
      final status = await Permission.microphone.request();
      if (!mounted) return;
      if (!status.isGranted) {
        _snack('يلزم الإذن باستخدام الميكروفون');
        setState(() => _mode = null);
        return;
      }
      setState(() => _phase = _Phase.ready);
      HapticFeedback.mediumImpact();
    }
  }

  // ─────────────────────────────────────────────────────────────────────────
  // listenAndRecord: TTS + recording simultaneously (Versant-style)
  // ─────────────────────────────────────────────────────────────────────────

  Future<void> _startListenAndRecord() async {
    _isListenAndRecordActive = true;
    _ttsIsReplay = false;

    final dir = await getTemporaryDirectory();
    _recordingPath =
        '${dir.path}/shadow_full_${DateTime.now().millisecondsSinceEpoch}.aac';

    // Start recorder first so we capture the full audio including TTS playback
    await _recorder.startRecorder(
      toFile: _recordingPath,
      codec: Codec.aacADTS,
    );

    _startAmplitudePolling();

    if (mounted) {
      setState(() => _phase = _Phase.recording);
      HapticFeedback.heavyImpact();
    }

    // Start TTS — the completion handler will NOT auto-stop recording;
    // the user taps "Done Speaking" to end.
    await _tts.speak(widget.phrase);
  }

  /// Called from the "Done Speaking" button in listenAndRecord mode.
  Future<void> _finishListenAndRecord() async {
    if (!_isListenAndRecordActive) return;
    _isListenAndRecordActive = false;
    await _tts.stop();
    HapticFeedback.lightImpact();
    _scaleCtrl.reverse();
    _stopAmplitudePolling();
    await _stopAndPlay();
  }

  // ─────────────────────────────────────────────────────────────────────────
  // Amplitude
  // ─────────────────────────────────────────────────────────────────────────

  void _startAmplitudePolling() {
    _everHadVoice = false;
    _voiceDetected = false;
    _waveHistory.fillRange(0, _waveHistory.length, 0.0);
    _recorderSub?.cancel();
    _recorderSub = _recorder.onProgress!.listen((d) {
      if (!mounted) return;
      final db = (d.decibels ?? _kSilenceThresholdDb)
          .clamp(_kSilenceThresholdDb, 0.0);
      final norm =
          ((db - _kSilenceThresholdDb) / (0.0 - _kSilenceThresholdDb))
              .clamp(0.0, 1.0);
      for (int i = _waveHistory.length - 1; i > 0; i--) {
        _waveHistory[i] = _waveHistory[i - 1];
      }
      _waveHistory[0] = norm;
      final isVoice = db > _kVoiceThresholdDb;
      if (isVoice) _everHadVoice = true;
      setState(() {
        _currentDb = db;
        _voiceDetected = isVoice;
      });
    });
  }

  void _stopAmplitudePolling() {
    _recorderSub?.cancel();
    _recorderSub = null;
    _ampTimer?.cancel();
    _ampTimer = null;
  }

  // ─────────────────────────────────────────────────────────────────────────
  // Actions (listenFirst / recordDirect shared flow)
  // ─────────────────────────────────────────────────────────────────────────

  Future<void> _startListening() async {
    _ttsIsReplay = false;
    setState(() => _phase = _Phase.speaking);
    await _tts.speak(widget.phrase);
  }

  Future<void> _replayOriginal() async {
    await _playerSub?.cancel();
    await _player.stop();
    _ttsIsReplay = true;
    setState(() => _phase = _Phase.speaking);
    await _tts.speak(widget.phrase);
  }

  Future<void> _skipTts() async {
    await _tts.stop();
    _ttsIsReplay = false;
    if (!mounted) return;
    setState(() {
      _phase = _Phase.ready;
      _highlightedWordIndex = -1;
    });
    HapticFeedback.mediumImpact();
  }

  Future<void> _skipPlayback() async {
    await _playerSub?.cancel();
    await _player.stop();
    if (!mounted) return;
    setState(() => _phase = _Phase.done);
    HapticFeedback.lightImpact();
  }

  /// Single-tap toggle: first tap → start recording, second tap → stop & play.
  Future<void> _onMicTap() async {
    // ── Stop recording ────────────────────────────────────────────────────
    if (_phase == _Phase.recording) {
      if (_isListenAndRecordActive) return; // listenAndRecord uses Done button
      HapticFeedback.lightImpact();
      _scaleCtrl.reverse();
      _stopAmplitudePolling();
      await _stopAndPlay();
      return;
    }

    // ── Start recording ───────────────────────────────────────────────────
    if (_phase != _Phase.ready && _phase != _Phase.done) return;

    if (_mode != _ShadowMode.recordDirect) {
      final status = await Permission.microphone.request();
      if (!status.isGranted) {
        if (mounted) _snack('يلزم الإذن باستخدام الميكروفون');
        return;
      }
    }

    HapticFeedback.heavyImpact();
    _scaleCtrl.forward();

    final dir = await getTemporaryDirectory();
    _recordingPath =
        '${dir.path}/shadow_full_${DateTime.now().millisecondsSinceEpoch}.aac';

    await _recorder.startRecorder(
      toFile: _recordingPath,
      codec: Codec.aacADTS,
    );

    _startAmplitudePolling();
    if (mounted) setState(() => _phase = _Phase.recording);
  }

  Future<void> _stopAndPlay() async {
    await _recorder.stopRecorder();
    if (!mounted) return;

    // Validate file exists
    if (_recordingPath == null) {
      setState(() => _phase = _Phase.ready);
      return;
    }
    final file = File(_recordingPath!);

    // Validate file is not empty/corrupted (must be at least 1 KB)
    if (!file.existsSync() || file.lengthSync() < 1024) {
      _clearRecording();
      setState(() => _phase = _Phase.ready);
      _snack('التسجيل قصير جداً — اضغط مع الاستمرار وتكلّم');
      return;
    }

    setState(() => _phase = _Phase.playback);
    await _playerSub?.cancel();

    try {
      await _player.setFilePath(_recordingPath!);
      await _player.play();
    } catch (_) {
      _clearRecording();
      if (mounted) {
        setState(() => _phase = _Phase.ready);
        _snack('تعذّر تشغيل التسجيل — حاول مجدداً');
      }
      return;
    }

    _playerSub = _player.playerStateStream.listen((s) {
      if (s.processingState == just_audio.ProcessingState.completed &&
          mounted) {
        setState(() {
          _phase = _Phase.done;
          _roundCount++;
        });
        HapticFeedback.mediumImpact();
      }
    });
  }

  Future<void> _replayUser() async {
    if (_recordingPath == null) return;
    await _tts.stop();
    await _playerSub?.cancel();
    setState(() => _phase = _Phase.playback);
    await _player.seek(Duration.zero);
    await _player.play();
    _playerSub = _player.playerStateStream.listen((s) {
      if (s.processingState == just_audio.ProcessingState.completed &&
          mounted) {
        setState(() => _phase = _Phase.done);
      }
    });
  }

  Future<void> _redo() async {
    await _tts.stop();
    await _player.stop();
    await _playerSub?.cancel();
    _stopAmplitudePolling();
    _clearRecording();
    _ttsIsReplay = false;
    _isListenAndRecordActive = false;

    if (_mode == _ShadowMode.listenFirst) {
      setState(() => _phase = _Phase.speaking);
      await _tts.speak(widget.phrase);
    } else if (_mode == _ShadowMode.listenAndRecord) {
      await _startListenAndRecord();
    } else {
      setState(() => _phase = _Phase.ready);
      HapticFeedback.mediumImpact();
    }
  }

  void _clearRecording() {
    if (_recordingPath != null) {
      final f = File(_recordingPath!);
      if (f.existsSync()) f.deleteSync();
      _recordingPath = null;
    }
  }

  /// Reset entirely → back to mode picker
  Future<void> _resetToModePicker() async {
    await _tts.stop();
    await _player.stop();
    await _playerSub?.cancel();
    _stopAmplitudePolling();
    _clearRecording();
    _isListenAndRecordActive = false;
    if (mounted) {
      setState(() {
        _mode = null;
        _phase = _Phase.idle;
        _roundCount = 0;
        _ttsIsReplay = false;
      });
    }
  }

  void _snack(String msg) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(msg),
        duration: const Duration(seconds: 2),
        backgroundColor: const Color(0xFF1C1C2E),
      ),
    );
  }

  // ─────────────────────────────────────────────────────────────────────────
  // Build
  // ─────────────────────────────────────────────────────────────────────────

  @override
  Widget build(BuildContext context) {
    return PopScope(
      onPopInvokedWithResult: (didPop, _) async {
        if (!didPop) return;
        _stopAmplitudePolling();
        await _tts.stop();
        if (_recorder.isRecording) await _recorder.stopRecorder();
      },
      child: Scaffold(
        backgroundColor: const Color(0xFF0D0D1A),
        appBar: _buildAppBar(),
        body: SafeArea(
          child: FadeTransition(
            opacity: _fadeAnim,
            child: _mode == null ? _buildModePicker() : _buildMainContent(),
          ),
        ),
      ),
    );
  }

  PreferredSizeWidget _buildAppBar() {
    return AppBar(
      backgroundColor: const Color(0xFF0D0D1A),
      elevation: 0,
      surfaceTintColor: Colors.transparent,
      leading: IconButton(
        icon: const Icon(Icons.arrow_back_ios_new_rounded, size: 18),
        color: Colors.white,
        onPressed: () => Navigator.of(context).pop(),
      ),
      title: Row(
        children: [
          Container(
            padding: const EdgeInsets.all(6),
            decoration: BoxDecoration(
              color: const Color(0xFF6C63FF).withOpacity(0.15),
              borderRadius: BorderRadius.circular(8),
              border: Border.all(
                color: const Color(0xFF6C63FF).withOpacity(0.3),
              ),
            ),
            child: const Icon(
              Icons.mic_none_rounded,
              color: Color(0xFF6C63FF),
              size: 15,
            ),
          ),
          const SizedBox(width: 10),
          const Text(
            'Shadowing',
            style: TextStyle(
              color: Colors.white,
              fontSize: 16,
              fontWeight: FontWeight.w700,
            ),
          ),
        ],
      ),
      actions: [
        if (_roundCount > 0)
          Padding(
            padding: const EdgeInsets.only(right: 6),
            child: Center(
              child: Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 4,
                ),
                decoration: BoxDecoration(
                  color: const Color(0xFF66BB6A).withOpacity(0.12),
                  borderRadius: BorderRadius.circular(20),
                  border: Border.all(
                    color: const Color(0xFF66BB6A).withOpacity(0.35),
                  ),
                ),
                child: Text(
                  '$_roundCount ${_roundCount == 1 ? 'مرة' : 'مرات'}',
                  style: const TextStyle(
                    color: Color(0xFF66BB6A),
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
            ),
          ),
        if (_mode != null)
          IconButton(
            icon: const Icon(Icons.refresh_rounded, size: 20),
            color: Colors.white38,
            tooltip: 'Reset',
            onPressed: _resetToModePicker,
          ),
        const SizedBox(width: 4),
      ],
      bottom: PreferredSize(
        preferredSize: const Size.fromHeight(1),
        child: Container(height: 1, color: Colors.white.withOpacity(0.06)),
      ),
    );
  }

  // ─────────────────────────────────────────────────────────────────────────
  // Mode Picker
  // ─────────────────────────────────────────────────────────────────────────

  Widget _buildModePicker() {
    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(24, 28, 24, 40),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            'كيف تريد البدء؟',
            style: TextStyle(
              color: Colors.white,
              fontSize: 22,
              fontWeight: FontWeight.w800,
              letterSpacing: 0.2,
            ),
          ),
          const SizedBox(height: 6),
          Text(
            'اختر طريقة التدريب على الجملة الكاملة',
            style: TextStyle(
              color: Colors.white.withOpacity(0.4),
              fontSize: 13,
            ),
          ),
          const SizedBox(height: 24),
          _PhrasePreviewCard(phrase: widget.phrase),
          const SizedBox(height: 28),
          _PhraseStatsRow(phrase: widget.phrase),
          const SizedBox(height: 28),

          // ── Mode 1: Listen First ──────────────────────────────────────────
          _ModeCard(
            icon: Icons.volume_up_rounded,
            color: const Color(0xFF00BFA5),
            title: 'استمع أولاً ثم سجّل',
            subtitle: 'ستسمع الجملة الكاملة بصوت واضح قبل أن تبدأ التسجيل',
            onTap: () => _selectMode(_ShadowMode.listenFirst),
          ),
          const SizedBox(height: 12),

          // ── Mode 2: Listen & Record simultaneously ─────────────────────────
          _ModeCard(
            icon: Icons.hearing_rounded,
            color: const Color(0xFFFFA726),
            title: 'استمع وسجّل في نفس الوقت',
            subtitle:
                'يبدأ التسجيل فور بدء الصوت — كرّر الجملة بينما تسمعها مباشرةً',
            badge: 'Versant',
            onTap: () => _selectMode(_ShadowMode.listenAndRecord),
          ),
          const SizedBox(height: 12),

          // ── Mode 3: Record Direct ─────────────────────────────────────────
          _ModeCard(
            icon: Icons.mic_rounded,
            color: const Color(0xFF6C63FF),
            title: 'سجّل مباشرةً',
            subtitle:
                'ابدأ التسجيل فوراً — مثالي إذا كنت تعرف الجملة جيداً',
            onTap: () => _selectMode(_ShadowMode.recordDirect),
          ),

          const SizedBox(height: 32),
          _TipCard(
            icon: Icons.tips_and_updates_outlined,
            color: const Color(0xFFFFA726),
            text:
                'نصيحة: الـ Shadowing هو تقنية تكرار الصوت فور سماعه لتحسين النطق والطلاقة. حاول تقليد الإيقاع والتنغيم.',
          ),
        ],
      ),
    );
  }

  // ─────────────────────────────────────────────────────────────────────────
  // Main content (after mode is chosen)
  // ─────────────────────────────────────────────────────────────────────────

  Widget _buildMainContent() {
    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(24, 20, 24, 40),
      child: Column(
        children: [
          _StatusChipFull(
            phase: _phase,
            isListenAndRecord: _isListenAndRecordActive,
          ),
          const SizedBox(height: 20),
          _FullPhraseCard(
            phrase: widget.phrase,
            phase: _phase,
            tokens: _tokens,
            sentences: _sentences,
            highlightedWordIndex: _highlightedWordIndex,
          ),
          const SizedBox(height: 24),
          if (_phase == _Phase.recording) ...[
            _LiveWaveformPanelFull(
              waveHistory: List.unmodifiable(_waveHistory),
              voiceDetected: _voiceDetected,
              everHadVoice: _everHadVoice,
              currentDb: _currentDb,
            ),
            const SizedBox(height: 20),
          ],
          _buildCentralButton(),
          const SizedBox(height: 28),
          _buildBottomRow(),
          if (_roundCount > 0) ...[
            const SizedBox(height: 24),
            _RoundsIndicator(count: _roundCount),
          ],
        ],
      ),
    );
  }

  // ─────────────────────────────────────────────────────────────────────────
  // Central button
  // ─────────────────────────────────────────────────────────────────────────

  Widget _buildCentralButton() {
    switch (_phase) {
      case _Phase.idle:
        return _PlayBtnFull(onTap: _startListening);

      case _Phase.speaking:
        return _PulsingIconWithSkipFull(
          icon: Icons.volume_up_rounded,
          color: const Color(0xFF00BFA5),
          label: 'استمع للجملة الكاملة…',
          skipLabel: 'تخطَّ',
          onSkip: _skipTts,
        );

      case _Phase.ready:
        return _TapMicBtnFull(
          scaleAnim: _scaleAnim,
          ringAnim: _ringAnim,
          isRecording: false,
          onTap: _onMicTap,
        );

      case _Phase.recording:
        if (_isListenAndRecordActive) {
          return _ListenAndRecordActiveFull(
            waveHistory: List.unmodifiable(_waveHistory),
            voiceDetected: _voiceDetected,
            onDone: _finishListenAndRecord,
          );
        }
        return _TapMicBtnFull(
          scaleAnim: _scaleAnim,
          ringAnim: _ringAnim,
          isRecording: true,
          voiceDetected: _voiceDetected,
          onTap: _onMicTap,
        );

      case _Phase.processing:
        return _PulsingIconFull(
          icon: Icons.hourglass_top_rounded,
          color: const Color(0xFF78909C),
          label: 'جاري المعالجة…',
        );

      case _Phase.playback:
        return _PulsingIconWithSkipFull(
          icon: Icons.headphones_rounded,
          color: const Color(0xFF29B6F6),
          label: 'يعزف تسجيلك…',
          skipLabel: 'تخطَّ',
          onSkip: _skipPlayback,
        );

      case _Phase.done:
        return _DoneSectionFull(
          hasRecording: _recordingPath != null,
          everHadVoice: _everHadVoice,
          onMicTap: _onMicTap,
          scaleAnim: _scaleAnim,
          ringAnim: _ringAnim,
          showHoldMic: _mode != _ShadowMode.listenAndRecord,
        );
    }
  }

  // ─────────────────────────────────────────────────────────────────────────
  // Bottom row
  // ─────────────────────────────────────────────────────────────────────────

  Widget _buildBottomRow() {
    if (_isListenAndRecordActive) return const SizedBox.shrink();
    if (_phase == _Phase.idle || _phase == _Phase.speaking) {
      return const SizedBox.shrink();
    }

    return Wrap(
      spacing: 10,
      runSpacing: 10,
      alignment: WrapAlignment.center,
      children: [
        if (_phase == _Phase.done && _recordingPath != null) ...[
          _GhostBtnFull(
            label: 'الأصل',
            icon: Icons.record_voice_over_rounded,
            color: const Color(0xFF00BFA5),
            onTap: _replayOriginal,
          ),
          _GhostBtnFull(
            label: 'صوتك',
            icon: Icons.hearing_rounded,
            color: const Color(0xFF29B6F6),
            onTap: _replayUser,
          ),
        ],
        if (_phase == _Phase.done || _phase == _Phase.ready)
          _GhostBtnFull(
            label: 'من الأول',
            icon: Icons.replay_rounded,
            color: const Color(0xFF6C63FF),
            onTap: _redo,
          ),
        if (_phase == _Phase.ready || _phase == _Phase.done)
          _GhostBtnFull(
            label: 'غيّر الوضع',
            icon: Icons.tune_rounded,
            color: Colors.white30,
            onTap: _resetToModePicker,
          ),
      ],
    );
  }
}

// ═════════════════════════════════════════════════════════════════════════════
// Sub-widgets
// ═════════════════════════════════════════════════════════════════════════════

// ─────────────────────────────────────────────────────────────────────────────
// Phrase preview card (mode picker)
// ─────────────────────────────────────────────────────────────────────────────

class _PhrasePreviewCard extends StatelessWidget {
  const _PhrasePreviewCard({required this.phrase});
  final String phrase;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 18),
      decoration: BoxDecoration(
        color: const Color(0xFF16162A),
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: Colors.white.withOpacity(0.08)),
      ),
      child: Text(
        phrase,
        textAlign: TextAlign.center,
        style: const TextStyle(
          color: Colors.white,
          fontSize: 18,
          fontWeight: FontWeight.w600,
          height: 1.6,
          letterSpacing: 0.2,
        ),
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Phrase stats row
// ─────────────────────────────────────────────────────────────────────────────

class _PhraseStatsRow extends StatelessWidget {
  const _PhraseStatsRow({required this.phrase});
  final String phrase;

  @override
  Widget build(BuildContext context) {
    final wordCount = phrase.trim().split(RegExp(r'\s+')).length;
    final charCount = phrase.replaceAll(' ', '').length;

    return Row(
      children: [
        _StatPill(
          label: '$wordCount كلمة',
          icon: Icons.text_fields_rounded,
          color: const Color(0xFF6C63FF),
        ),
        const SizedBox(width: 10),
        _StatPill(
          label: '$charCount حرف',
          icon: Icons.format_size_rounded,
          color: const Color(0xFF00BFA5),
        ),
        const SizedBox(width: 10),
        _StatPill(
          label: 'جملة كاملة',
          icon: Icons.article_outlined,
          color: const Color(0xFFFFA726),
        ),
      ],
    );
  }
}

class _StatPill extends StatelessWidget {
  const _StatPill({
    required this.label,
    required this.icon,
    required this.color,
  });
  final String label;
  final IconData icon;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(
        color: color.withOpacity(0.1),
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: color.withOpacity(0.3)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 12, color: color),
          const SizedBox(width: 4),
          Text(
            label,
            style: TextStyle(
              color: color,
              fontSize: 11,
              fontWeight: FontWeight.w600,
            ),
          ),
        ],
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Mode card  (supports an optional badge label)
// ─────────────────────────────────────────────────────────────────────────────

class _ModeCard extends StatefulWidget {
  const _ModeCard({
    required this.icon,
    required this.color,
    required this.title,
    required this.subtitle,
    required this.onTap,
    this.badge,
  });
  final IconData icon;
  final Color color;
  final String title;
  final String subtitle;
  final VoidCallback onTap;
  final String? badge;

  @override
  State<_ModeCard> createState() => _ModeCardState();
}

class _ModeCardState extends State<_ModeCard> {
  bool _pressed = false;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTapDown: (_) => setState(() => _pressed = true),
      onTapUp: (_) {
        setState(() => _pressed = false);
        widget.onTap();
      },
      onTapCancel: () => setState(() => _pressed = false),
      child: AnimatedScale(
        scale: _pressed ? 0.97 : 1.0,
        duration: const Duration(milliseconds: 100),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 150),
          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 18),
          decoration: BoxDecoration(
            color: _pressed
                ? widget.color.withOpacity(0.14)
                : widget.color.withOpacity(0.08),
            borderRadius: BorderRadius.circular(20),
            border: Border.all(
              color: widget.color.withOpacity(_pressed ? 0.5 : 0.25),
              width: 1.5,
            ),
            boxShadow: _pressed
                ? [
                    BoxShadow(
                      color: widget.color.withOpacity(0.2),
                      blurRadius: 20,
                    )
                  ]
                : [],
          ),
          child: Row(
            children: [
              Container(
                width: 52,
                height: 52,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: widget.color.withOpacity(0.15),
                  border: Border.all(
                    color: widget.color.withOpacity(0.35),
                    width: 1.5,
                  ),
                ),
                child: Icon(widget.icon, color: widget.color, size: 24),
              ),
              const SizedBox(width: 16),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Flexible(
                          child: Text(
                            widget.title,
                            style: TextStyle(
                              color: widget.color,
                              fontSize: 15,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ),
                        if (widget.badge != null) ...[
                          const SizedBox(width: 6),
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 7,
                              vertical: 2,
                            ),
                            decoration: BoxDecoration(
                              color: widget.color.withOpacity(0.2),
                              borderRadius: BorderRadius.circular(6),
                              border: Border.all(
                                color: widget.color.withOpacity(0.5),
                              ),
                            ),
                            child: Text(
                              widget.badge!,
                              style: TextStyle(
                                color: widget.color,
                                fontSize: 9,
                                fontWeight: FontWeight.w800,
                                letterSpacing: 0.5,
                              ),
                            ),
                          ),
                        ],
                      ],
                    ),
                    const SizedBox(height: 4),
                    Text(
                      widget.subtitle,
                      style: TextStyle(
                        color: Colors.white.withOpacity(0.45),
                        fontSize: 12,
                        height: 1.4,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              Icon(
                Icons.arrow_forward_ios_rounded,
                color: widget.color.withOpacity(0.5),
                size: 16,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Tip card
// ─────────────────────────────────────────────────────────────────────────────

class _TipCard extends StatelessWidget {
  const _TipCard({
    required this.icon,
    required this.color,
    required this.text,
  });
  final IconData icon;
  final Color color;
  final String text;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 14),
      decoration: BoxDecoration(
        color: color.withOpacity(0.07),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: color.withOpacity(0.2)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, size: 18, color: color),
          const SizedBox(width: 12),
          Expanded(
            child: Text(
              text,
              style: TextStyle(
                color: Colors.white.withOpacity(0.6),
                fontSize: 12.5,
                height: 1.6,
              ),
              textDirection: TextDirection.rtl,
            ),
          ),
        ],
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Status chip
// ─────────────────────────────────────────────────────────────────────────────

class _StatusChipFull extends StatelessWidget {
  const _StatusChipFull({
    required this.phase,
    this.isListenAndRecord = false,
  });
  final _Phase phase;
  final bool isListenAndRecord;

  String get _label {
    if (isListenAndRecord && phase == _Phase.recording) {
      return '● يسجّل ويستمع في آنٍ واحد';
    }
    return switch (phase) {
      _Phase.idle => 'اضغط للاستماع أولاً',
      _Phase.speaking => 'استمع جيداً للجملة الكاملة…',
      _Phase.ready => 'اضغط مع الاستمرار على الميكروفون',
      _Phase.recording => '● جاري التسجيل',
      _Phase.processing => 'جاري المعالجة…',
      _Phase.playback => 'يعزف تسجيلك…',
      _Phase.done => 'أحسنت! كيف كان صوتك؟',
    };
  }

  Color get _color {
    if (isListenAndRecord && phase == _Phase.recording) {
      return const Color(0xFFFFA726);
    }
    return switch (phase) {
      _Phase.idle => const Color(0xFF6C63FF),
      _Phase.speaking => const Color(0xFF00BFA5),
      _Phase.ready => const Color(0xFFFFA726),
      _Phase.recording => const Color(0xFFEF5350),
      _Phase.processing => const Color(0xFF78909C),
      _Phase.playback => const Color(0xFF29B6F6),
      _Phase.done => const Color(0xFF66BB6A),
    };
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedSwitcher(
      duration: const Duration(milliseconds: 300),
      transitionBuilder: (child, anim) =>
          FadeTransition(opacity: anim, child: child),
      child: Container(
        key: ValueKey('$phase-$isListenAndRecord'),
        padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 9),
        decoration: BoxDecoration(
          color: _color.withOpacity(0.1),
          borderRadius: BorderRadius.circular(30),
          border: Border.all(color: _color.withOpacity(0.3)),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 7,
              height: 7,
              decoration: BoxDecoration(color: _color, shape: BoxShape.circle),
            ),
            const SizedBox(width: 8),
            Text(
              _label,
              style: TextStyle(
                color: _color,
                fontSize: 13,
                fontWeight: FontWeight.w600,
                letterSpacing: 0.2,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Word token — carries the original char offsets so we can map TTS progress
// ─────────────────────────────────────────────────────────────────────────────

class _WordToken {
  const _WordToken({
    required this.display,
    required this.start,
    required this.end,
  });

  final String display;
  final int start; // inclusive char offset in the original phrase
  final int end;   // exclusive char offset in the original phrase

  /// Splits [phrase] into word + punctuation tokens, preserving offsets.
  static List<_WordToken> tokenise(String phrase) {
    final tokens = <_WordToken>[];
    final re = RegExp(r'\S+');
    for (final m in re.allMatches(phrase)) {
      tokens.add(_WordToken(
        display: m.group(0)!,
        start: m.start,
        end: m.end,
      ));
    }
    return tokens;
  }

  /// True if this token ends a sentence (ends with . ? !)
  bool get isSentenceEnd {
    if (display.isEmpty) return false;
    return '.?!'.contains(display[display.length - 1]);
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Sentence — a contiguous slice of tokens that form one sentence.
// ─────────────────────────────────────────────────────────────────────────────

class _Sentence {
  const _Sentence({required this.tokens, required this.startIndex});

  /// The tokens that belong to this sentence.
  final List<_WordToken> tokens;

  /// Index of the first token in the global [_tokens] list.
  final int startIndex;

  int get endIndex => startIndex + tokens.length - 1;

  /// Split a flat token list into sentences on . ? !
  static List<_Sentence> fromTokens(List<_WordToken> tokens) {
    final sentences = <_Sentence>[];
    var start = 0;
    for (var i = 0; i < tokens.length; i++) {
      if (tokens[i].isSentenceEnd || i == tokens.length - 1) {
        sentences.add(_Sentence(
          tokens: tokens.sublist(start, i + 1),
          startIndex: start,
        ));
        start = i + 1;
      }
    }
    // If nothing was split (no sentence-ending punctuation), wrap everything
    if (sentences.isEmpty) {
      sentences.add(_Sentence(tokens: tokens, startIndex: 0));
    }
    return sentences;
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Full phrase card
// During TTS: shows sentences as separate scrollable sections, auto-scrolling
//             to keep the active sentence in view.
// Otherwise:  plain text.
// ─────────────────────────────────────────────────────────────────────────────

class _FullPhraseCard extends StatelessWidget {
  const _FullPhraseCard({
    required this.phrase,
    required this.phase,
    required this.tokens,
    required this.sentences,
    required this.highlightedWordIndex,
  });

  final String phrase;
  final _Phase phase;
  final List<_WordToken> tokens;
  final List<_Sentence> sentences;
  final int highlightedWordIndex;

  static const _teal = Color(0xFF00BFA5);

  Color get _borderColor => switch (phase) {
        _Phase.idle => Colors.white.withOpacity(0.06),
        _Phase.speaking => _teal.withOpacity(0.45),
        _Phase.ready => const Color(0xFFFFA726).withOpacity(0.45),
        _Phase.recording => const Color(0xFFEF5350).withOpacity(0.45),
        _Phase.processing => Colors.white.withOpacity(0.08),
        _Phase.playback => const Color(0xFF29B6F6).withOpacity(0.45),
        _Phase.done => const Color(0xFF66BB6A).withOpacity(0.45),
      };

  bool get _isSpeaking => phase == _Phase.speaking;

  @override
  Widget build(BuildContext context) {
    return AnimatedContainer(
      duration: const Duration(milliseconds: 500),
      curve: Curves.easeOut,
      width: double.infinity,
      decoration: BoxDecoration(
        color: const Color(0xFF16162A),
        borderRadius: BorderRadius.circular(22),
        border: Border.all(color: _borderColor, width: 1.5),
        boxShadow: [
          BoxShadow(color: _borderColor.withOpacity(0.12), blurRadius: 24),
        ],
      ),
      child: AnimatedSwitcher(
        duration: const Duration(milliseconds: 350),
        switchInCurve: Curves.easeOut,
        switchOutCurve: Curves.easeIn,
        child: _isSpeaking
            ? _SentenceScrollView(
                key: const ValueKey('sentences'),
                sentences: sentences,
                highlightedWordIndex: highlightedWordIndex,
              )
            : _PlainPhraseText(
                key: const ValueKey('plain'),
                phrase: phrase,
              ),
      ),
    );
  }
}

// ─── Plain text view (non-speaking phases) ───────────────────────────────────

class _PlainPhraseText extends StatelessWidget {
  const _PlainPhraseText({super.key, required this.phrase});
  final String phrase;

  @override
  Widget build(BuildContext context) {
    return ConstrainedBox(
      constraints: const BoxConstraints(maxHeight: 260),
      child: SingleChildScrollView(
        padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 20),
        child: Text(
          phrase,
          textAlign: TextAlign.center,
          style: const TextStyle(
            color: Colors.white,
            fontSize: 20,
            fontWeight: FontWeight.w600,
            height: 1.65,
            letterSpacing: 0.3,
          ),
        ),
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Sentence scroll view
// Renders each sentence as its own card row; auto-scrolls so the active
// sentence stays in the visible area.
// ─────────────────────────────────────────────────────────────────────────────

class _SentenceScrollView extends StatefulWidget {
  const _SentenceScrollView({
    super.key,
    required this.sentences,
    required this.highlightedWordIndex,
  });

  final List<_Sentence> sentences;
  final int highlightedWordIndex;

  @override
  State<_SentenceScrollView> createState() => _SentenceScrollViewState();
}

class _SentenceScrollViewState extends State<_SentenceScrollView> {
  final _scrollCtrl = ScrollController();

  /// One GlobalKey per sentence so we can measure & scroll to it.
  late final List<GlobalKey> _sentenceKeys;

  @override
  void initState() {
    super.initState();
    _sentenceKeys =
        List.generate(widget.sentences.length, (_) => GlobalKey());
  }

  @override
  void didUpdateWidget(_SentenceScrollView old) {
    super.didUpdateWidget(old);
    // When the highlighted word changes, scroll the active sentence into view.
    if (widget.highlightedWordIndex != old.highlightedWordIndex &&
        widget.highlightedWordIndex >= 0) {
      _scrollToActiveSentence();
    }
  }

  /// Find which sentence contains the highlighted word and scroll to it.
  void _scrollToActiveSentence() {
    final idx = widget.highlightedWordIndex;
    for (int i = 0; i < widget.sentences.length; i++) {
      final s = widget.sentences[i];
      if (idx >= s.startIndex && idx <= s.endIndex) {
        _scrollSentenceIntoView(i);
        break;
      }
    }
  }

  void _scrollSentenceIntoView(int sentenceIndex) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final key = _sentenceKeys[sentenceIndex];
      final ctx = key.currentContext;
      if (ctx == null) return;
      // Smoothly animate so the sentence row is centred in the scroll area.
      Scrollable.ensureVisible(
        ctx,
        duration: const Duration(milliseconds: 350),
        curve: Curves.easeInOut,
        alignment: 0.3, // show near the top of the viewport
      );
    });
  }

  @override
  void dispose() {
    _scrollCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return ConstrainedBox(
      constraints: const BoxConstraints(maxHeight: 300),
      child: SingleChildScrollView(
        controller: _scrollCtrl,
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            for (int i = 0; i < widget.sentences.length; i++) ...[
              _SentenceRow(
                key: _sentenceKeys[i],
                sentence: widget.sentences[i],
                highlightedWordIndex: widget.highlightedWordIndex,
                isActiveSentence: _isActiveSentence(i),
                sentenceNumber: widget.sentences.length > 1 ? i + 1 : null,
              ),
              if (i < widget.sentences.length - 1) _SentenceDivider(index: i),
            ],
          ],
        ),
      ),
    );
  }

  bool _isActiveSentence(int i) {
    if (widget.highlightedWordIndex < 0) return false;
    final s = widget.sentences[i];
    return widget.highlightedWordIndex >= s.startIndex &&
        widget.highlightedWordIndex <= s.endIndex;
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// One sentence block
// ─────────────────────────────────────────────────────────────────────────────

class _SentenceRow extends StatelessWidget {
  const _SentenceRow({
    super.key,
    required this.sentence,
    required this.highlightedWordIndex,
    required this.isActiveSentence,
    this.sentenceNumber,
  });

  final _Sentence sentence;
  final int highlightedWordIndex;
  final bool isActiveSentence;
  final int? sentenceNumber;

  static const _teal = Color(0xFF00BFA5);

  @override
  Widget build(BuildContext context) {
    return AnimatedContainer(
      duration: const Duration(milliseconds: 300),
      curve: Curves.easeOut,
      margin: const EdgeInsets.symmetric(vertical: 4),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: isActiveSentence
            ? _teal.withOpacity(0.07)
            : Colors.transparent,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(
          color: isActiveSentence
              ? _teal.withOpacity(0.3)
              : Colors.transparent,
          width: 1,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (sentenceNumber != null)
            Padding(
              padding: const EdgeInsets.only(bottom: 6),
              child: _SentenceNumberBadge(
                number: sentenceNumber!,
                isActive: isActiveSentence,
              ),
            ),
          Wrap(
            spacing: 5,
            runSpacing: 8,
            alignment: WrapAlignment.start,
            children: [
              for (int i = 0; i < sentence.tokens.length; i++)
                _WordChip(
                  word: sentence.tokens[i].display,
                  isHighlighted:
                      sentence.startIndex + i == highlightedWordIndex,
                  isPast: highlightedWordIndex >= 0 &&
                      sentence.startIndex + i < highlightedWordIndex,
                  isDimmed: !isActiveSentence && highlightedWordIndex >= 0,
                ),
            ],
          ),
        ],
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Sentence number badge  (shown only when there is more than one sentence)
// ─────────────────────────────────────────────────────────────────────────────

class _SentenceNumberBadge extends StatelessWidget {
  const _SentenceNumberBadge({required this.number, required this.isActive});
  final int number;
  final bool isActive;

  static const _teal = Color(0xFF00BFA5);

  @override
  Widget build(BuildContext context) {
    final color = isActive ? _teal : Colors.white.withOpacity(0.2);
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
          decoration: BoxDecoration(
            color: color.withOpacity(0.12),
            borderRadius: BorderRadius.circular(6),
            border: Border.all(color: color.withOpacity(0.4)),
          ),
          child: Text(
            'جملة $number',
            style: TextStyle(
              color: color,
              fontSize: 9,
              fontWeight: FontWeight.w700,
              letterSpacing: 0.3,
            ),
          ),
        ),
      ],
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Decorative divider between sentences
// ─────────────────────────────────────────────────────────────────────────────

class _SentenceDivider extends StatelessWidget {
  const _SentenceDivider({required this.index});
  final int index;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 2, horizontal: 8),
      child: Row(
        children: [
          Expanded(
            child: Container(
              height: 1,
              color: Colors.white.withOpacity(0.06),
            ),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8),
            child: Icon(
              Icons.arrow_forward_ios_rounded,
              size: 9,
              color: Colors.white.withOpacity(0.15),
            ),
          ),
          Expanded(
            child: Container(
              height: 1,
              color: Colors.white.withOpacity(0.06),
            ),
          ),
        ],
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Single word chip  (extended with isDimmed for inactive-sentence fading)
// ─────────────────────────────────────────────────────────────────────────────

class _WordChip extends StatelessWidget {
  const _WordChip({
    required this.word,
    required this.isHighlighted,
    required this.isPast,
    this.isDimmed = false,
  });

  final String word;
  final bool isHighlighted;
  final bool isPast;

  /// When another sentence is active, dim this chip further.
  final bool isDimmed;

  static const _teal = Color(0xFF00BFA5);

  @override
  Widget build(BuildContext context) {
    // Colour logic:
    //  highlighted → bright teal bg + white bold text + glow
    //  past        → muted teal tint, semi-transparent
    //  dimmed      → very faint (other sentence is active)
    //  upcoming    → dim white
    final Color bgColor = isHighlighted
        ? _teal.withOpacity(0.22)
        : isPast
            ? _teal.withOpacity(0.07)
            : isDimmed
                ? Colors.white.withOpacity(0.02)
                : Colors.white.withOpacity(0.04);

    final Color borderColor = isHighlighted
        ? _teal.withOpacity(0.75)
        : isPast
            ? _teal.withOpacity(0.2)
            : Colors.white.withOpacity(0.06);

    final Color textColor = isHighlighted
        ? Colors.white
        : isPast
            ? _teal.withOpacity(0.6)
            : isDimmed
                ? Colors.white.withOpacity(0.2)
                : Colors.white.withOpacity(0.45);

    final double fontSize = isHighlighted ? 18.0 : 16.0;
    final FontWeight fontWeight =
        isHighlighted ? FontWeight.w800 : FontWeight.w500;

    return AnimatedContainer(
      duration: const Duration(milliseconds: 140),
      curve: Curves.easeOut,
      padding: EdgeInsets.symmetric(
        horizontal: isHighlighted ? 12 : 9,
        vertical: isHighlighted ? 7 : 5,
      ),
      decoration: BoxDecoration(
        color: bgColor,
        borderRadius: BorderRadius.circular(isHighlighted ? 12 : 8),
        border: Border.all(color: borderColor, width: isHighlighted ? 1.5 : 1),
        boxShadow: isHighlighted
            ? [
                BoxShadow(
                  color: _teal.withOpacity(0.35),
                  blurRadius: 14,
                  spreadRadius: 1,
                ),
              ]
            : [],
      ),
      child: AnimatedDefaultTextStyle(
        duration: const Duration(milliseconds: 140),
        style: TextStyle(
          color: textColor,
          fontSize: fontSize,
          fontWeight: fontWeight,
          letterSpacing: isHighlighted ? 0.4 : 0.2,
          height: 1.2,
        ),
        child: Text(word),
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// NEW: Listen-and-Record active panel
// ─────────────────────────────────────────────────────────────────────────────

class _ListenAndRecordActiveFull extends StatefulWidget {
  const _ListenAndRecordActiveFull({
    required this.waveHistory,
    required this.voiceDetected,
    required this.onDone,
  });

  final List<double> waveHistory;
  final bool voiceDetected;
  final VoidCallback onDone;

  @override
  State<_ListenAndRecordActiveFull> createState() =>
      _ListenAndRecordActiveFullState();
}

class _ListenAndRecordActiveFullState
    extends State<_ListenAndRecordActiveFull>
    with SingleTickerProviderStateMixin {
  late AnimationController _ctrl;
  late Animation<double> _anim;

  static const _amber = Color(0xFFFFA726);

  @override
  void initState() {
    super.initState();
    _ctrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 900),
    )..repeat(reverse: true);
    _anim = Tween<double>(begin: 0.88, end: 1.08)
        .animate(CurvedAnimation(parent: _ctrl, curve: Curves.easeInOut));
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        AnimatedBuilder(
          animation: _anim,
          builder: (_, __) => Transform.scale(
            scale: _anim.value,
            child: Container(
              width: 110,
              height: 110,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: _amber.withOpacity(0.1),
                border: Border.all(color: _amber.withOpacity(0.5), width: 2),
                boxShadow: [
                  BoxShadow(
                    color: _amber.withOpacity(0.25),
                    blurRadius: 30,
                    spreadRadius: 2,
                  ),
                ],
              ),
              child: Stack(
                alignment: Alignment.center,
                children: [
                  Positioned(
                    left: 20,
                    child: Icon(Icons.volume_up_rounded,
                        color: _amber.withOpacity(0.7), size: 28),
                  ),
                  Positioned(
                    right: 20,
                    child:
                        Icon(Icons.mic_rounded, color: _amber, size: 28),
                  ),
                ],
              ),
            ),
          ),
        ),
        const SizedBox(height: 14),
        Text(
          'استمع وكرّر الجملة الآن',
          style: TextStyle(
            color: _amber.withOpacity(0.9),
            fontSize: 15,
            fontWeight: FontWeight.w700,
            letterSpacing: 0.2,
          ),
        ),
        const SizedBox(height: 4),
        Text(
          'الميكروفون يسجّل أثناء تشغيل الصوت',
          style: TextStyle(
            color: Colors.white.withOpacity(0.35),
            fontSize: 12,
          ),
        ),
        const SizedBox(height: 28),
        GestureDetector(
          onTap: widget.onDone,
          child: Container(
            padding:
                const EdgeInsets.symmetric(horizontal: 36, vertical: 16),
            decoration: BoxDecoration(
              color: _amber.withOpacity(0.12),
              borderRadius: BorderRadius.circular(50),
              border: Border.all(color: _amber.withOpacity(0.5), width: 1.5),
              boxShadow: [
                BoxShadow(
                  color: _amber.withOpacity(0.15),
                  blurRadius: 20,
                ),
              ],
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(Icons.check_circle_outline_rounded,
                    color: _amber, size: 20),
                const SizedBox(width: 10),
                Text(
                  'انتهيت من التكرار',
                  style: TextStyle(
                    color: _amber,
                    fontSize: 15,
                    fontWeight: FontWeight.w700,
                    letterSpacing: 0.3,
                  ),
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
// Live waveform panel
// ─────────────────────────────────────────────────────────────────────────────

class _LiveWaveformPanelFull extends StatelessWidget {
  const _LiveWaveformPanelFull({
    required this.waveHistory,
    required this.voiceDetected,
    required this.everHadVoice,
    required this.currentDb,
  });

  final List<double> waveHistory;
  final bool voiceDetected;
  final bool everHadVoice;
  final double currentDb;

  String get _stateLabel {
    if (voiceDetected) return 'صوت مُسجَّل ✓';
    if (everHadVoice) return 'في انتظار الكلام…';
    return 'لم يُكتشف صوت بعد';
  }

  Color get _stateColor {
    if (voiceDetected) return const Color(0xFF66BB6A);
    if (everHadVoice) return const Color(0xFFFFA726);
    return const Color(0xFFEF5350);
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 16),
      decoration: BoxDecoration(
        color: const Color(0xFF16162A),
        borderRadius: BorderRadius.circular(20),
        border:
            Border.all(color: _stateColor.withOpacity(0.3), width: 1.2),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              _BlinkingDotFull(color: _stateColor, active: voiceDetected),
              const SizedBox(width: 8),
              Text(
                _stateLabel,
                style: TextStyle(
                  color: _stateColor,
                  fontSize: 13,
                  fontWeight: FontWeight.w700,
                ),
              ),
              const Spacer(),
              Text(
                '${currentDb.toStringAsFixed(1)} dB',
                style: TextStyle(
                  color: Colors.white.withOpacity(0.3),
                  fontSize: 11,
                  fontFamily: 'monospace',
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),
          SizedBox(
            height: 56,
            child: CustomPaint(
              painter: _HistoryWavePainterFull(
                history: waveHistory,
                activeColor: _stateColor,
                inactiveColor: Colors.white.withOpacity(0.08),
                voiceThreshold:
                    ((_kVoiceThresholdDb - _kSilenceThresholdDb) /
                            (0.0 - _kSilenceThresholdDb))
                        .clamp(0.0, 1.0),
              ),
              size: const Size(double.infinity, 56),
            ),
          ),
          const SizedBox(height: 12),
          _DbLevelBarFull(db: currentDb, color: _stateColor),
        ],
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Blinking dot
// ─────────────────────────────────────────────────────────────────────────────

class _BlinkingDotFull extends StatefulWidget {
  const _BlinkingDotFull({required this.color, required this.active});
  final Color color;
  final bool active;

  @override
  State<_BlinkingDotFull> createState() => _BlinkingDotFullState();
}

class _BlinkingDotFullState extends State<_BlinkingDotFull>
    with SingleTickerProviderStateMixin {
  late AnimationController _ctrl;

  @override
  void initState() {
    super.initState();
    _ctrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 600),
    )..repeat(reverse: true);
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _ctrl,
      builder: (_, __) => Container(
        width: 9,
        height: 9,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          color: widget.active
              ? widget.color.withOpacity(0.4 + _ctrl.value * 0.6)
              : widget.color.withOpacity(0.5),
          boxShadow: widget.active
              ? [
                  BoxShadow(
                    color: widget.color.withOpacity(0.5 * _ctrl.value),
                    blurRadius: 8,
                    spreadRadius: 1,
                  )
                ]
              : [],
        ),
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Waveform painter
// ─────────────────────────────────────────────────────────────────────────────

class _HistoryWavePainterFull extends CustomPainter {
  const _HistoryWavePainterFull({
    required this.history,
    required this.activeColor,
    required this.inactiveColor,
    required this.voiceThreshold,
  });

  final List<double> history;
  final Color activeColor;
  final Color inactiveColor;
  final double voiceThreshold;

  @override
  void paint(Canvas canvas, Size size) {
    final barWidth = (size.width / history.length) * 0.6;
    final gap = (size.width / history.length) * 0.4;
    final cy = size.height / 2;
    const minH = 3.0;
    final maxH = size.height * 0.9;

    for (int i = 0; i < history.length; i++) {
      final dataIdx = history.length - 1 - i;
      final value = history[dataIdx];
      final isVoice = value > voiceThreshold;
      final color = isVoice ? activeColor : inactiveColor;
      final ageFraction = i / (history.length - 1);
      final opacity = (1.0 - ageFraction * 0.75).clamp(0.2, 1.0);
      final paint = Paint()
        ..color = color.withOpacity(opacity)
        ..strokeCap = StrokeCap.round
        ..strokeWidth = barWidth;
      final h = (minH + (maxH - minH) * value).clamp(minH, maxH);
      final x = gap / 2 + i * (barWidth + gap) + barWidth / 2;
      canvas.drawLine(Offset(x, cy - h / 2), Offset(x, cy + h / 2), paint);
    }

    final threshPaint = Paint()
      ..color = activeColor.withOpacity(0.2)
      ..strokeWidth = 1;
    final ty = cy - (maxH / 2) * voiceThreshold * 0.9;
    _drawDashed(
        canvas, Offset(0, ty), Offset(size.width, ty), threshPaint, 6, 4);
    _drawDashed(
      canvas,
      Offset(0, cy + (maxH / 2) * voiceThreshold * 0.9),
      Offset(size.width, cy + (maxH / 2) * voiceThreshold * 0.9),
      threshPaint,
      6,
      4,
    );
  }

  void _drawDashed(
      Canvas c, Offset a, Offset b, Paint p, double on, double off) {
    final total = (b - a).distance;
    final dir = (b - a) / total;
    double dist = 0;
    while (dist < total) {
      final start = a + dir * dist;
      final end = a + dir * (dist + on).clamp(0, total);
      c.drawLine(start, end, p);
      dist += on + off;
    }
  }

  @override
  bool shouldRepaint(_HistoryWavePainterFull old) =>
      old.history != history || old.activeColor != activeColor;
}

// ─────────────────────────────────────────────────────────────────────────────
// dB level bar
// ─────────────────────────────────────────────────────────────────────────────

class _DbLevelBarFull extends StatelessWidget {
  const _DbLevelBarFull({required this.db, required this.color});
  final double db;
  final Color color;

  @override
  Widget build(BuildContext context) {
    final fraction =
        ((db - _kSilenceThresholdDb) / (0.0 - _kSilenceThresholdDb))
            .clamp(0.0, 1.0);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Text(
              'مستوى الصوت',
              style: TextStyle(
                  color: Colors.white.withOpacity(0.4), fontSize: 10),
            ),
            const Spacer(),
            Text(
              'الحد الأدنى للتسجيل',
              style: TextStyle(color: color.withOpacity(0.5), fontSize: 10),
            ),
          ],
        ),
        const SizedBox(height: 6),
        Stack(
          children: [
            Container(
              height: 6,
              decoration: BoxDecoration(
                color: Colors.white.withOpacity(0.07),
                borderRadius: BorderRadius.circular(3),
              ),
            ),
            Positioned(
              left: ((_kVoiceThresholdDb - _kSilenceThresholdDb) /
                          (0.0 - _kSilenceThresholdDb))
                      .clamp(0.0, 1.0) *
                  (MediaQuery.of(context).size.width - 88),
              top: 0,
              bottom: 0,
              child: Container(
                width: 2,
                decoration: BoxDecoration(
                  color: color.withOpacity(0.6),
                  borderRadius: BorderRadius.circular(1),
                ),
              ),
            ),
            AnimatedFractionallySizedBox(
              duration: const Duration(milliseconds: _kAmplitudePollMs),
              widthFactor: fraction,
              child: Container(
                height: 6,
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(3),
                  gradient: LinearGradient(
                    colors: [const Color(0xFFEF5350), color],
                  ),
                ),
              ),
            ),
          ],
        ),
      ],
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Play button
// ─────────────────────────────────────────────────────────────────────────────

class _PlayBtnFull extends StatelessWidget {
  const _PlayBtnFull({required this.onTap});
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        width: 96,
        height: 96,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          gradient: const LinearGradient(
            colors: [Color(0xFF00BFA5), Color(0xFF007A6E)],
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
          ),
          boxShadow: [
            BoxShadow(
              color: const Color(0xFF00BFA5).withOpacity(0.35),
              blurRadius: 28,
            ),
          ],
        ),
        child: const Icon(
          Icons.play_arrow_rounded,
          color: Colors.white,
          size: 44,
        ),
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Tap-to-record mic button  (single tap starts; second tap stops)
// ─────────────────────────────────────────────────────────────────────────────

class _TapMicBtnFull extends StatelessWidget {
  const _TapMicBtnFull({
    required this.scaleAnim,
    required this.ringAnim,
    required this.isRecording,
    required this.onTap,
    this.voiceDetected = false,
  });

  final Animation<double> scaleAnim;
  final Animation<double> ringAnim;
  final bool isRecording;
  final bool voiceDetected;
  final VoidCallback onTap;

  static const _red = Color(0xFFEF5350);
  static const _green = Color(0xFF66BB6A);
  static const _orange = Color(0xFFFFA726);

  @override
  Widget build(BuildContext context) {
    final color = isRecording ? (voiceDetected ? _green : _red) : _orange;

    return GestureDetector(
      onTap: onTap,
      child: AnimatedBuilder(
        animation: Listenable.merge([scaleAnim, ringAnim]),
        builder: (_, __) => SizedBox(
          width: 160,
          height: 160,
          child: Stack(
            alignment: Alignment.center,
            children: [
              // Pulsing rings while recording
              if (isRecording) ...[
                Transform.scale(
                  scale: 0.85 + ringAnim.value * 0.55,
                  child: Container(
                    width: 160,
                    height: 160,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      border: Border.all(
                        color: color.withOpacity(
                          (1 - ringAnim.value).clamp(0, 1) * 0.6,
                        ),
                        width: 2,
                      ),
                    ),
                  ),
                ),
                Transform.scale(
                  scale: 0.7 + ringAnim.value * 0.4,
                  child: Container(
                    width: 160,
                    height: 160,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      border: Border.all(
                        color: color.withOpacity(
                          (1 - ringAnim.value).clamp(0, 1) * 0.25,
                        ),
                        width: 1.5,
                      ),
                    ),
                  ),
                ),
              ],
              // Main circle button
              Transform.scale(
                scale: scaleAnim.value,
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 200),
                  width: 106,
                  height: 106,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: color.withOpacity(0.12),
                    border: Border.all(color: color, width: 2.5),
                    boxShadow: [
                      BoxShadow(
                        color: color.withOpacity(isRecording ? 0.5 : 0.2),
                        blurRadius: isRecording ? 40 : 16,
                      ),
                    ],
                  ),
                  child: Icon(
                    isRecording
                        ? Icons.stop_rounded   // clear stop icon while recording
                        : Icons.mic_rounded,
                    color: color,
                    size: 42,
                  ),
                ),
              ),
              // Label below the button
              Positioned(
                bottom: 0,
                child: AnimatedSwitcher(
                  duration: const Duration(milliseconds: 200),
                  child: Text(
                    isRecording
                        ? (voiceDetected ? 'اضغط للإيقاف ✓' : 'اضغط للإيقاف')
                        : 'اضغط للتسجيل',
                    key: ValueKey('$isRecording-$voiceDetected'),
                    style: TextStyle(
                      color: color.withOpacity(0.85),
                      fontSize: 12,
                      fontWeight: FontWeight.w700,
                      letterSpacing: 0.3,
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
// Pulsing icon (no skip)
// ─────────────────────────────────────────────────────────────────────────────

class _PulsingIconFull extends StatefulWidget {
  const _PulsingIconFull({
    required this.icon,
    required this.color,
    required this.label,
  });
  final IconData icon;
  final Color color;
  final String label;

  @override
  State<_PulsingIconFull> createState() => _PulsingIconFullState();
}

class _PulsingIconFullState extends State<_PulsingIconFull>
    with SingleTickerProviderStateMixin {
  late AnimationController _ctrl;
  late Animation<double> _anim;

  @override
  void initState() {
    super.initState();
    _ctrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 900),
    )..repeat(reverse: true);
    _anim = Tween<double>(begin: 0.88, end: 1.08)
        .animate(CurvedAnimation(parent: _ctrl, curve: Curves.easeInOut));
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        AnimatedBuilder(
          animation: _anim,
          builder: (_, __) => Transform.scale(
            scale: _anim.value,
            child: Container(
              width: 96,
              height: 96,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: widget.color.withOpacity(0.1),
                border: Border.all(
                  color: widget.color.withOpacity(0.45),
                  width: 2,
                ),
                boxShadow: [
                  BoxShadow(
                    color: widget.color.withOpacity(0.2),
                    blurRadius: 24,
                  ),
                ],
              ),
              child: Icon(widget.icon, color: widget.color, size: 40),
            ),
          ),
        ),
        const SizedBox(height: 12),
        Text(
          widget.label,
          style: TextStyle(
            color: widget.color.withOpacity(0.7),
            fontSize: 14,
            fontWeight: FontWeight.w500,
          ),
        ),
      ],
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Pulsing icon WITH skip
// ─────────────────────────────────────────────────────────────────────────────

class _PulsingIconWithSkipFull extends StatefulWidget {
  const _PulsingIconWithSkipFull({
    required this.icon,
    required this.color,
    required this.label,
    required this.skipLabel,
    required this.onSkip,
  });
  final IconData icon;
  final Color color;
  final String label;
  final String skipLabel;
  final VoidCallback onSkip;

  @override
  State<_PulsingIconWithSkipFull> createState() =>
      _PulsingIconWithSkipFullState();
}

class _PulsingIconWithSkipFullState extends State<_PulsingIconWithSkipFull>
    with SingleTickerProviderStateMixin {
  late AnimationController _ctrl;
  late Animation<double> _anim;

  @override
  void initState() {
    super.initState();
    _ctrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 900),
    )..repeat(reverse: true);
    _anim = Tween<double>(begin: 0.88, end: 1.08)
        .animate(CurvedAnimation(parent: _ctrl, curve: Curves.easeInOut));
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        AnimatedBuilder(
          animation: _anim,
          builder: (_, __) => Transform.scale(
            scale: _anim.value,
            child: Container(
              width: 96,
              height: 96,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: widget.color.withOpacity(0.1),
                border: Border.all(
                  color: widget.color.withOpacity(0.45),
                  width: 2,
                ),
                boxShadow: [
                  BoxShadow(
                    color: widget.color.withOpacity(0.2),
                    blurRadius: 24,
                  ),
                ],
              ),
              child: Icon(widget.icon, color: widget.color, size: 40),
            ),
          ),
        ),
        const SizedBox(height: 12),
        Text(
          widget.label,
          style: TextStyle(
            color: widget.color.withOpacity(0.7),
            fontSize: 14,
            fontWeight: FontWeight.w500,
          ),
        ),
        const SizedBox(height: 16),
        GestureDetector(
          onTap: widget.onSkip,
          child: Container(
            padding:
                const EdgeInsets.symmetric(horizontal: 22, vertical: 10),
            decoration: BoxDecoration(
              color: Colors.white.withOpacity(0.05),
              borderRadius: BorderRadius.circular(20),
              border: Border.all(color: Colors.white.withOpacity(0.12)),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  widget.skipLabel,
                  style: TextStyle(
                    color: Colors.white.withOpacity(0.45),
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(width: 6),
                Icon(
                  Icons.skip_next_rounded,
                  color: Colors.white.withOpacity(0.35),
                  size: 16,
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
// Done section
// ─────────────────────────────────────────────────────────────────────────────

class _DoneSectionFull extends StatelessWidget {
  const _DoneSectionFull({
    required this.hasRecording,
    required this.everHadVoice,
    required this.onMicTap,
    required this.scaleAnim,
    required this.ringAnim,
    this.showHoldMic = true,
  });
  final bool hasRecording;
  final bool everHadVoice;
  final VoidCallback onMicTap;
  final Animation<double> scaleAnim;
  final Animation<double> ringAnim;
  final bool showHoldMic;

  @override
  Widget build(BuildContext context) {
    final badgeColor =
        everHadVoice ? const Color(0xFF66BB6A) : const Color(0xFFEF5350);
    final voiceLabel = everHadVoice
        ? 'أحسنت! سجّل مرة أخرى؟'
        : 'لم يُكتشف صوت — حاول مجدداً';

    return Column(
      children: [
        Container(
          padding:
              const EdgeInsets.symmetric(horizontal: 20, vertical: 9),
          decoration: BoxDecoration(
            color: badgeColor.withOpacity(0.1),
            borderRadius: BorderRadius.circular(20),
            border: Border.all(color: badgeColor.withOpacity(0.3)),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                everHadVoice
                    ? Icons.check_circle_outline_rounded
                    : Icons.warning_amber_rounded,
                color: badgeColor,
                size: 16,
              ),
              const SizedBox(width: 6),
              Text(
                voiceLabel,
                style: TextStyle(
                  color: badgeColor,
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
          ),
        ),
        if (showHoldMic) ...[
          const SizedBox(height: 20),
          _TapMicBtnFull(
            scaleAnim: scaleAnim,
            ringAnim: ringAnim,
            isRecording: false,
            onTap: onMicTap,
          ),
        ],
      ],
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Ghost button
// ─────────────────────────────────────────────────────────────────────────────

class _GhostBtnFull extends StatelessWidget {
  const _GhostBtnFull({
    required this.label,
    required this.icon,
    required this.color,
    required this.onTap,
  });
  final String label;
  final IconData icon;
  final Color color;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
        decoration: BoxDecoration(
          color: color.withOpacity(0.08),
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: color.withOpacity(0.25)),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, color: color, size: 18),
            const SizedBox(width: 7),
            Text(
              label,
              style: TextStyle(
                color: color,
                fontSize: 13,
                fontWeight: FontWeight.w700,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Rounds indicator
// ─────────────────────────────────────────────────────────────────────────────

class _RoundsIndicator extends StatelessWidget {
  const _RoundsIndicator({required this.count});
  final int count;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 14),
      decoration: BoxDecoration(
        color: const Color(0xFF6C63FF).withOpacity(0.08),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color: const Color(0xFF6C63FF).withOpacity(0.2),
        ),
      ),
      child: Row(
        children: [
          const Icon(
            Icons.repeat_rounded,
            color: Color(0xFF6C63FF),
            size: 18,
          ),
          const SizedBox(width: 10),
          Text(
            'كررت التسجيل $count ${count == 1 ? 'مرة' : 'مرات'} في هذه الجلسة',
            style: const TextStyle(
              color: Color(0xFF6C63FF),
              fontSize: 13,
              fontWeight: FontWeight.w600,
            ),
          ),
          const Spacer(),
          Wrap(
            spacing: 4,
            children: List.generate(
              count.clamp(0, 10),
              (i) => Container(
                width: 8,
                height: 8,
                decoration: const BoxDecoration(
                  shape: BoxShape.circle,
                  color: Color(0xFF6C63FF),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}