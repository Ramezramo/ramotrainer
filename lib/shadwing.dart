// ─────────────────────────────────────────────────────────────────────────────
// shadowing_fab.dart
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

// ─────────────────────────────────────────────────────────────────────────────
// Constants
// ─────────────────────────────────────────────────────────────────────────────

const _kWaveBarCount = 40;
const _kAmplitudePollMs = 60;
const _kVoiceThresholdDb = -28.0;
const _kSilenceThresholdDb = -50.0;

// ─────────────────────────────────────────────────────────────────────────────
// Mode enum  ← NEW
// ─────────────────────────────────────────────────────────────────────────────

enum _ShadowMode {
  /// User listens to TTS first, then records
  listenFirst,

  /// User records straight away (no TTS intro)
  recordDirect,
}

// ─────────────────────────────────────────────────────────────────────────────
// Phase enum
// ─────────────────────────────────────────────────────────────────────────────

enum _Phase { idle, speaking, ready, recording, processing, playback, done }

// ─────────────────────────────────────────────────────────────────────────────
// FAB
// ─────────────────────────────────────────────────────────────────────────────

class ShadowingFab extends StatefulWidget {
  const ShadowingFab({super.key, required this.sentence, this.langCode = 'de'});

  final String sentence;
  final String langCode;

  @override
  State<ShadowingFab> createState() => _ShadowingFabState();
}

class _ShadowingFabState extends State<ShadowingFab> {
  double _right = 20;
  double _bottom = 120;
  bool _dragging = false;

  static const double _fabSize = 48.0;

  void _openSheet() {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) =>
          _ShadowSheet(sentence: widget.sentence, langCode: widget.langCode),
    );
  }

  @override
  Widget build(BuildContext context) {
    final screenSize = MediaQuery.of(context).size;

    return Positioned(
      right: _right.clamp(0.0, screenSize.width - _fabSize),
      bottom: _bottom.clamp(0.0, screenSize.height - _fabSize - 80),
      child: GestureDetector(
        onPanStart: (_) => setState(() => _dragging = true),
        onPanUpdate: (details) {
          setState(() {
            _right = (_right - details.delta.dx)
                .clamp(0.0, screenSize.width - _fabSize);
            _bottom = (_bottom - details.delta.dy)
                .clamp(0.0, screenSize.height - _fabSize - 80);
          });
        },
        onPanEnd: (_) => setState(() => _dragging = false),
        onTap: _openSheet,
        child: AnimatedScale(
          scale: _dragging ? 1.15 : 1.0,
          duration: const Duration(milliseconds: 150),
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 150),
            width: _fabSize,
            height: _fabSize,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: const Color(0xFF1C1C2E),
              border: Border.all(
                color: Colors.white.withOpacity(_dragging ? 0.3 : 0.15),
                width: 1,
              ),
              boxShadow: [
                BoxShadow(
                  color: Colors.black.withOpacity(_dragging ? 0.55 : 0.3),
                  blurRadius: _dragging ? 24 : 10,
                  spreadRadius: _dragging ? 3 : 0,
                ),
                if (_dragging)
                  BoxShadow(
                    color: const Color(0xFF6C63FF).withOpacity(0.25),
                    blurRadius: 20,
                    spreadRadius: 2,
                  ),
              ],
            ),
            child: const Icon(
              Icons.mic_none_rounded,
              color: Colors.white,
              size: 22,
            ),
          ),
        ),
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Bottom Sheet
// ─────────────────────────────────────────────────────────────────────────────

class _ShadowSheet extends StatefulWidget {
  const _ShadowSheet({required this.sentence, required this.langCode});

  final String sentence;
  final String langCode;

  @override
  State<_ShadowSheet> createState() => _ShadowSheetState();
}

class _ShadowSheetState extends State<_ShadowSheet>
    with TickerProviderStateMixin {
  // ── Services ──────────────────────────────────────────────────────────────
  final FlutterTts _tts = FlutterTts();
  final FlutterSoundRecorder _recorder = FlutterSoundRecorder();
  final just_audio.AudioPlayer _player = just_audio.AudioPlayer();
  StreamSubscription<just_audio.PlayerState>? _playerSub;
  StreamSubscription<RecordingDisposition>? _recorderSub;
  bool _recorderReady = false;

  // ── Mode selection  ← NEW ─────────────────────────────────────────────────
  _ShadowMode? _mode; // null = not chosen yet → show picker

  // ── State ─────────────────────────────────────────────────────────────────
  _Phase _phase = _Phase.idle;
  String? _recordingPath;
  bool _ttsIsReplay = false;

  // ── Amplitude / waveform ──────────────────────────────────────────────────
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
      duration: const Duration(milliseconds: 500),
    )..forward();
    _fadeAnim = CurvedAnimation(parent: _fadeCtrl, curve: Curves.easeOut);

    _initTts();
    _initRecorder();
    StudyLog.start(type: SessionType.shadowing, subtitle: widget.sentence);
  }

  Future<void> _initTts() async {
    final lang = widget.langCode == 'en' ? 'en-US' : 'de-DE';
    await _tts.setLanguage(lang);
    await _tts.setSpeechRate(0.45);
    await _tts.setVolume(1.0);
    await _tts.setPitch(1.0);
    _tts.setCompletionHandler(() {
      if (!mounted) return;
      if (_phase != _Phase.speaking) return;
      if (_ttsIsReplay) {
        // After replay → go back to done so user can record again or compare
        setState(() => _phase = _Phase.done);
      } else {
        // After initial listen → go to ready-to-record
        setState(() => _phase = _Phase.ready);
        HapticFeedback.mediumImpact();
      }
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
    if (_recorderReady) {
      _recorder.closeRecorder();
    }
    _player.stop();
    _player.dispose();
    _ringCtrl.dispose();
    _scaleCtrl.dispose();
    _fadeCtrl.dispose();
    super.dispose();
  }

  // ─────────────────────────────────────────────────────────────────────────
  // Mode selection  ← NEW
  // ─────────────────────────────────────────────────────────────────────────

  /// Called when the user taps one of the two mode cards.
  Future<void> _selectMode(_ShadowMode mode) async {
    setState(() => _mode = mode);

    if (mode == _ShadowMode.listenFirst) {
      await _startListening();
    } else {
      // Direct record: pre-request mic permission early so there's no delay
      final status = await Permission.microphone.request();
      if (!mounted) return;
      if (!status.isGranted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Microphone permission required.'),
            backgroundColor: Color(0xFFEF5350),
          ),
        );
        // Reset so user can pick again
        setState(() => _mode = null);
        return;
      }
      // Go straight to ready state so the mic button is shown immediately
      setState(() => _phase = _Phase.ready);
      HapticFeedback.mediumImpact();
    }
  }

  // ─────────────────────────────────────────────────────────────────────────
  // Amplitude polling
  // ─────────────────────────────────────────────────────────────────────────

  void _startAmplitudePolling() {
    _everHadVoice = false;
    _voiceDetected = false;
    _waveHistory.fillRange(0, _waveHistory.length, 0.0);

    _recorderSub?.cancel();
    _recorderSub = _recorder.onProgress!.listen((disposition) {
      if (!mounted) return;
      final db = (disposition.decibels ?? _kSilenceThresholdDb)
          .clamp(_kSilenceThresholdDb, 0.0);
      final normalised =
          ((db - _kSilenceThresholdDb) / (0.0 - _kSilenceThresholdDb))
              .clamp(0.0, 1.0);

      for (int i = _waveHistory.length - 1; i > 0; i--) {
        _waveHistory[i] = _waveHistory[i - 1];
      }
      _waveHistory[0] = normalised;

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
  // Actions
  // ─────────────────────────────────────────────────────────────────────────

  Future<void> _startListening() async {
    _ttsIsReplay = false;
    setState(() => _phase = _Phase.speaking);
    await _tts.speak(widget.sentence);
  }

  Future<void> _replayOriginal() async {
    await _playerSub?.cancel();
    await _player.stop();
    _ttsIsReplay = true;
    setState(() => _phase = _Phase.speaking);
    await _tts.speak(widget.sentence);
  }

  /// Skip TTS mid-speech → go straight to the mic button.
  Future<void> _skipTts() async {
    await _tts.stop();
    // Prevent the completion handler from firing and overriding our state
    _ttsIsReplay = false;
    if (!mounted) return;
    setState(() => _phase = _Phase.ready);
    HapticFeedback.mediumImpact();
  }

  /// Skip user-recording playback → jump straight to done.
  Future<void> _skipPlayback() async {
    await _playerSub?.cancel();
    await _player.stop();
    if (!mounted) return;
    setState(() => _phase = _Phase.done);
    HapticFeedback.lightImpact();
  }

  Future<void> _onMicDown() async {
    if (_phase != _Phase.ready && _phase != _Phase.done) return;

    // In direct-record mode permission was already granted; skip re-request
    if (_mode != _ShadowMode.recordDirect) {
      final status = await Permission.microphone.request();
      if (!status.isGranted) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text('Microphone permission required.'),
              backgroundColor: Color(0xFFEF5350),
            ),
          );
        }
        return;
      }
    }

    HapticFeedback.heavyImpact();
    _scaleCtrl.forward();

    final dir = await getTemporaryDirectory();
    _recordingPath =
        '${dir.path}/shadow_${DateTime.now().millisecondsSinceEpoch}.aac';

    await _recorder.startRecorder(
      toFile: _recordingPath,
      codec: Codec.aacADTS,
    );

    _startAmplitudePolling();
    if (mounted) setState(() => _phase = _Phase.recording);
  }

  Future<void> _onMicUp() async {
    if (_phase != _Phase.recording) return;
    HapticFeedback.lightImpact();
    _scaleCtrl.reverse();
    _stopAmplitudePolling();
    await _stopAndPlay();
  }

Future<void> _stopAndPlay() async {
  // Stop recorder while still showing recording UI — no processing limbo
  await _recorder.stopRecorder();

  if (!mounted) return;

  // Validate file exists
  if (_recordingPath == null || !File(_recordingPath!).existsSync()) {
    setState(() => _phase = _Phase.ready);
    return;
  }

  // Validate file is not empty/corrupted (must be at least 1 KB)
  final fileSize = File(_recordingPath!).lengthSync();
  if (fileSize < 1024) {
    File(_recordingPath!).deleteSync();
    _recordingPath = null;
    if (mounted) {
      setState(() => _phase = _Phase.ready);
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('التسجيل قصير جداً — اضغط مع الاستمرار وتكلّم'),
          backgroundColor: Color(0xFFEF5350),
          duration: Duration(seconds: 2),
        ),
      );
    }
    return;
  }

  // Jump straight to playback
  setState(() => _phase = _Phase.playback);

  try {
    await _playerSub?.cancel();
    await _player.setFilePath(_recordingPath!);
    await _player.play();

    _playerSub = _player.playerStateStream.listen((s) {
      if (s.processingState == just_audio.ProcessingState.completed &&
          mounted) {
        setState(() => _phase = _Phase.done);
        HapticFeedback.mediumImpact();
      }
    });
  } catch (e) {
    // Playback failed — clean up and let user try again
    if (_recordingPath != null) {
      final f = File(_recordingPath!);
      if (f.existsSync()) f.deleteSync();
      _recordingPath = null;
    }
    if (mounted) {
      setState(() => _phase = _Phase.ready);
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('تعذّر تشغيل التسجيل — حاول مجدداً'),
          backgroundColor: Color(0xFFEF5350),
          duration: Duration(seconds: 2),
        ),
      );
    }
  }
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
    if (_recordingPath != null) {
      final f = File(_recordingPath!);
      if (f.existsSync()) f.deleteSync();
      _recordingPath = null;
    }
    _ttsIsReplay = false;

    if (_mode == _ShadowMode.listenFirst) {
      // Redo = listen again then record
      setState(() => _phase = _Phase.speaking);
      await _tts.speak(widget.sentence);
    } else {
      // Direct mode redo = go straight back to ready
      setState(() => _phase = _Phase.ready);
      HapticFeedback.mediumImpact();
    }
  }

  /// Full reset: clears mode too, so user sees the picker again.
  Future<void> _reset() async {
    await _tts.stop();
    await _player.stop();
    await _playerSub?.cancel();
    _stopAmplitudePolling();
    if (_recordingPath != null) {
      final f = File(_recordingPath!);
      if (f.existsSync()) f.deleteSync();
      _recordingPath = null;
    }
    if (mounted) Navigator.of(context).pop();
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
      child: FadeTransition(
        opacity: _fadeAnim,
        child: Container(
          decoration: const BoxDecoration(
            color: Color(0xFF0D0D1A),
            borderRadius: BorderRadius.vertical(top: Radius.circular(32)),
          ),
          child: SafeArea(
            top: false,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(28, 0, 28, 28),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  // Drag handle
                  Center(
                    child: Container(
                      margin: const EdgeInsets.only(top: 14, bottom: 24),
                      width: 36,
                      height: 4,
                      decoration: BoxDecoration(
                        color: Colors.white.withOpacity(0.15),
                        borderRadius: BorderRadius.circular(2),
                      ),
                    ),
                  ),

                  // ── Mode picker OR normal content ────────────────────────
                  if (_mode == null)
                    _ModePicker(
                      sentence: widget.sentence,
                      onSelect: _selectMode,
                    )
                  else ...[
                    _StatusChip(phase: _phase),
                    const SizedBox(height: 22),
                    _SentenceCard(sentence: widget.sentence, phase: _phase),
                    const SizedBox(height: 28),
                    if (_phase == _Phase.recording) ...[
                      _LiveWaveformPanel(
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
                  ],

                  const SizedBox(height: 8),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  // ─────────────────────────────────────────────────────────────────────────
  // Central button factory
  // ─────────────────────────────────────────────────────────────────────────

  Widget _buildCentralButton() {
    switch (_phase) {
      case _Phase.idle:
        // Should not reach here after mode is selected, but guard anyway
        return _PlayButton(onTap: _startListening);

      case _Phase.speaking:
        return _PulsingIconWithSkip(
          icon: Icons.volume_up_rounded,
          color: const Color(0xFF00BFA5),
          label: 'استمع…',
          skipLabel: 'تخطَّ',
          onSkip: _skipTts,
        );

      case _Phase.ready:
        return _HoldMicButton(
          scaleAnim: _scaleAnim,
          ringAnim: _ringAnim,
          isRecording: false,
          onDown: _onMicDown,
          onUp: _onMicUp,
        );

      case _Phase.recording:
        return _HoldMicButton(
          scaleAnim: _scaleAnim,
          ringAnim: _ringAnim,
          isRecording: true,
          voiceDetected: _voiceDetected,
          onDown: _onMicDown,
          onUp: _onMicUp,
        );

      case _Phase.processing:
        return _PulsingIcon(
          icon: Icons.hourglass_top_rounded,
          color: const Color(0xFF78909C),
          label: 'جاري المعالجة…',
        );

      case _Phase.playback:
        return _PulsingIconWithSkip(
          icon: Icons.headphones_rounded,
          color: const Color(0xFF29B6F6),
          label: 'يعزف…',
          skipLabel: 'تخطَّ',
          onSkip: _skipPlayback,
        );

      case _Phase.done:
        return _DoneButton(
          hasRecording: _recordingPath != null,
          everHadVoice: _everHadVoice,
          onHoldMicDown: _onMicDown,
          onHoldMicUp: _onMicUp,
          scaleAnim: _scaleAnim,
          ringAnim: _ringAnim,
        );
    }
  }

  // ─────────────────────────────────────────────────────────────────────────
  // Bottom row
  // ─────────────────────────────────────────────────────────────────────────

  Widget _buildBottomRow() {
    if (_phase == _Phase.idle || _phase == _Phase.speaking) {
      return const SizedBox.shrink();
    }

    return Row(
      children: [
        if (_phase == _Phase.done && _recordingPath != null) ...[
          Expanded(
            child: _GhostButton(
              label: 'الأصل',
              icon: Icons.record_voice_over_rounded,
              color: const Color(0xFF00BFA5),
              onTap: _replayOriginal,
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: _GhostButton(
              label: 'صوتك',
              icon: Icons.hearing_rounded,
              color: const Color(0xFF29B6F6),
              onTap: _replayUser,
            ),
          ),
          const SizedBox(width: 10),
        ],
        if (_phase == _Phase.done) ...[
          Expanded(
            child: _GhostButton(
              label: 'من الأول',
              icon: Icons.replay_rounded,
              color: const Color(0xFF6C63FF),
              onTap: _redo,
            ),
          ),
          const SizedBox(width: 10),
        ],
        if (_phase == _Phase.ready || _phase == _Phase.done)
          _GhostButton(
            label: '',
            icon: Icons.close_rounded,
            color: Colors.white30,
            onTap: _reset,
            compact: true,
          ),
      ],
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Mode Picker  ← NEW WIDGET
// ─────────────────────────────────────────────────────────────────────────────

class _ModePicker extends StatelessWidget {
  const _ModePicker({
    required this.sentence,
    required this.onSelect,
  });

  final String sentence;
  final ValueChanged<_ShadowMode> onSelect;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        // Title
        const Text(
          'كيف تريد البدء؟',
          style: TextStyle(
            color: Colors.white,
            fontSize: 20,
            fontWeight: FontWeight.w700,
            letterSpacing: 0.2,
          ),
        ),
        const SizedBox(height: 6),
        Text(
          'اختر طريقة التدريب',
          style: TextStyle(
            color: Colors.white.withOpacity(0.4),
            fontSize: 13,
          ),
        ),
        const SizedBox(height: 20),

        // Sentence preview (collapsed, non-interactive)
        Container(
          width: double.infinity,
          padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 14),
          decoration: BoxDecoration(
            color: const Color(0xFF16162A),
            borderRadius: BorderRadius.circular(16),
            border:
                Border.all(color: Colors.white.withOpacity(0.07), width: 1),
          ),
          child: Text(
            sentence,
            textAlign: TextAlign.center,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              color: Colors.white.withOpacity(0.65),
              fontSize: 15,
              fontWeight: FontWeight.w500,
              height: 1.5,
            ),
          ),
        ),
        const SizedBox(height: 24),

        // Option cards
        _ModeCard(
          icon: Icons.volume_up_rounded,
          color: const Color(0xFF00BFA5),
          title: 'استمع أولاً ثم سجّل',
          subtitle: 'ستسمع الجملة بصوت واضح قبل أن تبدأ التسجيل',
          onTap: () => onSelect(_ShadowMode.listenFirst),
        ),
        const SizedBox(height: 12),
        _ModeCard(
          icon: Icons.mic_rounded,
          color: const Color(0xFF6C63FF),
          title: 'سجّل مباشرةً',
          subtitle: 'ابدأ التسجيل فوراً — مثالي إذا كنت تعرف الجملة',
          onTap: () => onSelect(_ShadowMode.recordDirect),
        ),
        const SizedBox(height: 4),
      ],
    );
  }
}

class _ModeCard extends StatefulWidget {
  const _ModeCard({
    required this.icon,
    required this.color,
    required this.title,
    required this.subtitle,
    required this.onTap,
  });

  final IconData icon;
  final Color color;
  final String title;
  final String subtitle;
  final VoidCallback onTap;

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
                      spreadRadius: 0,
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
                    Text(
                      widget.title,
                      style: TextStyle(
                        color: widget.color,
                        fontSize: 15,
                        fontWeight: FontWeight.w700,
                        letterSpacing: 0.1,
                      ),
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
// Live Waveform Panel
// ─────────────────────────────────────────────────────────────────────────────

class _LiveWaveformPanel extends StatelessWidget {
  const _LiveWaveformPanel({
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

  Color get _barColor {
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
        border: Border.all(color: _stateColor.withOpacity(0.3), width: 1.2),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              _BlinkingDot(color: _stateColor, active: voiceDetected),
              const SizedBox(width: 8),
              Text(
                _stateLabel,
                style: TextStyle(
                  color: _stateColor,
                  fontSize: 13,
                  fontWeight: FontWeight.w700,
                  letterSpacing: 0.3,
                ),
              ),
              const Spacer(),
              Text(
                '${currentDb.toStringAsFixed(1)} dB',
                style: TextStyle(
                  color: Colors.white.withOpacity(0.35),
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
              painter: _HistoryWavePainter(
                history: waveHistory,
                activeColor: _barColor,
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
          _DbLevelBar(db: currentDb, color: _stateColor),
        ],
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Blinking dot
// ─────────────────────────────────────────────────────────────────────────────

class _BlinkingDot extends StatefulWidget {
  const _BlinkingDot({required this.color, required this.active});
  final Color color;
  final bool active;

  @override
  State<_BlinkingDot> createState() => _BlinkingDotState();
}

class _BlinkingDotState extends State<_BlinkingDot>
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
                  ),
                ]
              : [],
        ),
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Scrolling history waveform painter
// ─────────────────────────────────────────────────────────────────────────────

class _HistoryWavePainter extends CustomPainter {
  const _HistoryWavePainter({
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
  bool shouldRepaint(_HistoryWavePainter old) =>
      old.history != history || old.activeColor != activeColor;
}

// ─────────────────────────────────────────────────────────────────────────────
// dB level bar
// ─────────────────────────────────────────────────────────────────────────────

class _DbLevelBar extends StatelessWidget {
  const _DbLevelBar({required this.db, required this.color});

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
                color: Colors.white.withOpacity(0.4),
                fontSize: 10,
                letterSpacing: 0.5,
              ),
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
                  (MediaQuery.of(context).size.width - 96),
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
                    stops: const [0.0, 1.0],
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
// Status chip
// ─────────────────────────────────────────────────────────────────────────────

class _StatusChip extends StatelessWidget {
  const _StatusChip({required this.phase});
  final _Phase phase;

  String get _label => switch (phase) {
        _Phase.idle => 'اضغط للاستماع أولاً',
        _Phase.speaking => 'استمع جيداً…',
        _Phase.ready => 'اضغط مع الاستمرار على الميكروفون وتكلّم',
        _Phase.recording => '● جاري التسجيل',
        _Phase.processing => 'جاري المعالجة…',
        _Phase.playback => 'يعزف تسجيلك…',
        _Phase.done => 'أحسنت! كيف كان صوتك؟',
      };

  Color get _color => switch (phase) {
        _Phase.idle => const Color(0xFF6C63FF),
        _Phase.speaking => const Color(0xFF00BFA5),
        _Phase.ready => const Color(0xFFFFA726),
        _Phase.recording => const Color(0xFFEF5350),
        _Phase.processing => const Color(0xFF78909C),
        _Phase.playback => const Color(0xFF29B6F6),
        _Phase.done => const Color(0xFF66BB6A),
      };

  @override
  Widget build(BuildContext context) {
    return AnimatedSwitcher(
      duration: const Duration(milliseconds: 300),
      transitionBuilder: (child, anim) =>
          FadeTransition(opacity: anim, child: child),
      child: Container(
        key: ValueKey(phase),
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
        decoration: BoxDecoration(
          color: _color.withOpacity(0.1),
          borderRadius: BorderRadius.circular(30),
          border: Border.all(color: _color.withOpacity(0.3), width: 1),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 7,
              height: 7,
              decoration:
                  BoxDecoration(color: _color, shape: BoxShape.circle),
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
// Sentence card
// ─────────────────────────────────────────────────────────────────────────────

class _SentenceCard extends StatelessWidget {
  const _SentenceCard({required this.sentence, required this.phase});
  final String sentence;
  final _Phase phase;

  Color get _borderColor => switch (phase) {
        _Phase.idle => Colors.white.withOpacity(0.06),
        _Phase.speaking => const Color(0xFF00BFA5).withOpacity(0.4),
        _Phase.ready => const Color(0xFFFFA726).withOpacity(0.4),
        _Phase.recording => const Color(0xFFEF5350).withOpacity(0.4),
        _Phase.processing => Colors.white.withOpacity(0.08),
        _Phase.playback => const Color(0xFF29B6F6).withOpacity(0.4),
        _Phase.done => const Color(0xFF66BB6A).withOpacity(0.4),
      };

  @override
  Widget build(BuildContext context) {
    return AnimatedContainer(
      duration: const Duration(milliseconds: 500),
      curve: Curves.easeOut,
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 22),
      decoration: BoxDecoration(
        color: const Color(0xFF16162A),
        borderRadius: BorderRadius.circular(22),
        border: Border.all(color: _borderColor, width: 1.5),
        boxShadow: [
          BoxShadow(
            color: _borderColor.withOpacity(0.15),
            blurRadius: 24,
            spreadRadius: 0,
          ),
        ],
      ),
      child: Text(
        sentence,
        textAlign: TextAlign.center,
        style: const TextStyle(
          color: Colors.white,
          fontSize: 21,
          fontWeight: FontWeight.w600,
          height: 1.55,
          letterSpacing: 0.3,
        ),
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Play button
// ─────────────────────────────────────────────────────────────────────────────

class _PlayButton extends StatelessWidget {
  const _PlayButton({required this.onTap});
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        width: 88,
        height: 88,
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
        child:
            const Icon(Icons.play_arrow_rounded, color: Colors.white, size: 40),
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Hold-to-record mic button
// ─────────────────────────────────────────────────────────────────────────────

class _HoldMicButton extends StatelessWidget {
  const _HoldMicButton({
    required this.scaleAnim,
    required this.ringAnim,
    required this.isRecording,
    required this.onDown,
    required this.onUp,
    this.voiceDetected = false,
  });

  final Animation<double> scaleAnim;
  final Animation<double> ringAnim;
  final bool isRecording;
  final bool voiceDetected;
  final AsyncCallback onDown;
  final AsyncCallback onUp;

  static const _red = Color(0xFFEF5350);
  static const _green = Color(0xFF66BB6A);
  static const _orange = Color(0xFFFFA726);

  @override
  Widget build(BuildContext context) {
    final color = isRecording ? (voiceDetected ? _green : _red) : _orange;

    return GestureDetector(
      onTapDown: (_) => onDown(),
      onTapUp: (_) => onUp(),
      onTapCancel: () => onUp(),
      child: AnimatedBuilder(
        animation: Listenable.merge([scaleAnim, ringAnim]),
        builder: (_, __) {
          return SizedBox(
            width: 140,
            height: 140,
            child: Stack(
              alignment: Alignment.center,
              children: [
                if (isRecording) ...[
                  Transform.scale(
                    scale: 0.85 + ringAnim.value * 0.55,
                    child: Container(
                      width: 140,
                      height: 140,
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
                      width: 140,
                      height: 140,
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
                Transform.scale(
                  scale: scaleAnim.value,
                  child: AnimatedContainer(
                    duration: const Duration(milliseconds: 200),
                    width: 96,
                    height: 96,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: color.withOpacity(0.12),
                      border: Border.all(color: color, width: 2.5),
                      boxShadow: [
                        BoxShadow(
                          color:
                              color.withOpacity(isRecording ? 0.5 : 0.2),
                          blurRadius: isRecording ? 36 : 16,
                        ),
                      ],
                    ),
                    child: Icon(
                      isRecording
                          ? (voiceDetected
                              ? Icons.mic_rounded
                              : Icons.mic_off_rounded)
                          : Icons.mic_none_rounded,
                      color: color,
                      size: 38,
                    ),
                  ),
                ),
                Positioned(
                  bottom: 0,
                  child: AnimatedSwitcher(
                    duration: const Duration(milliseconds: 200),
                    child: Text(
                      isRecording
                          ? (voiceDetected
                              ? 'صوتك مسجَّل ✓'
                              : 'ارفع إصبعك للإيقاف')
                          : 'اضغط مع الاستمرار',
                      key: ValueKey('$isRecording-$voiceDetected'),
                      style: TextStyle(
                        color: color.withOpacity(0.85),
                        fontSize: 11,
                        fontWeight: FontWeight.w700,
                        letterSpacing: 0.3,
                      ),
                    ),
                  ),
                ),
              ],
            ),
          );
        },
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Done button
// ─────────────────────────────────────────────────────────────────────────────

class _DoneButton extends StatelessWidget {
  const _DoneButton({
    required this.hasRecording,
    required this.everHadVoice,
    required this.onHoldMicDown,
    required this.onHoldMicUp,
    required this.scaleAnim,
    required this.ringAnim,
  });

  final bool hasRecording;
  final bool everHadVoice;
  final AsyncCallback onHoldMicDown;
  final AsyncCallback onHoldMicUp;
  final Animation<double> scaleAnim;
  final Animation<double> ringAnim;

  @override
  Widget build(BuildContext context) {
    final voiceLabel = everHadVoice
        ? 'أحسنت! سجّل مرة أخرى؟'
        : 'لم يُكتشف صوت — حاول مجدداً';
    final badgeColor =
        everHadVoice ? const Color(0xFF66BB6A) : const Color(0xFFEF5350);

    return Column(
      children: [
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 8),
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
        const SizedBox(height: 20),
        _HoldMicButton(
          scaleAnim: scaleAnim,
          ringAnim: ringAnim,
          isRecording: false,
          onDown: onHoldMicDown,
          onUp: onHoldMicUp,
        ),
      ],
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Pulsing icon
// ─────────────────────────────────────────────────────────────────────────────

class _PulsingIcon extends StatefulWidget {
  const _PulsingIcon({
    required this.icon,
    required this.color,
    required this.label,
  });
  final IconData icon;
  final Color color;
  final String label;

  @override
  State<_PulsingIcon> createState() => _PulsingIconState();
}

class _PulsingIconState extends State<_PulsingIcon>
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
    _anim = Tween<double>(begin: 0.88, end: 1.08).animate(
      CurvedAnimation(parent: _ctrl, curve: Curves.easeInOut),
    );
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
              width: 88,
              height: 88,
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
              child: Icon(widget.icon, color: widget.color, size: 36),
            ),
          ),
        ),
        const SizedBox(height: 12),
        Text(
          widget.label,
          style: TextStyle(
            color: widget.color.withOpacity(0.7),
            fontSize: 13,
            fontWeight: FontWeight.w500,
          ),
        ),
      ],
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Pulsing icon WITH skip button
// ─────────────────────────────────────────────────────────────────────────────

class _PulsingIconWithSkip extends StatefulWidget {
  const _PulsingIconWithSkip({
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
  State<_PulsingIconWithSkip> createState() => _PulsingIconWithSkipState();
}

class _PulsingIconWithSkipState extends State<_PulsingIconWithSkip>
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
    _anim = Tween<double>(begin: 0.88, end: 1.08).animate(
      CurvedAnimation(parent: _ctrl, curve: Curves.easeInOut),
    );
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
              width: 88,
              height: 88,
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
              child: Icon(widget.icon, color: widget.color, size: 36),
            ),
          ),
        ),
        const SizedBox(height: 12),
        Text(
          widget.label,
          style: TextStyle(
            color: widget.color.withOpacity(0.7),
            fontSize: 13,
            fontWeight: FontWeight.w500,
          ),
        ),
        const SizedBox(height: 16),
        GestureDetector(
          onTap: widget.onSkip,
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 9),
            decoration: BoxDecoration(
              color: Colors.white.withOpacity(0.05),
              borderRadius: BorderRadius.circular(20),
              border: Border.all(
                color: Colors.white.withOpacity(0.12),
                width: 1,
              ),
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
                    letterSpacing: 0.2,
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
// Ghost button
// ─────────────────────────────────────────────────────────────────────────────

class _GhostButton extends StatelessWidget {
  const _GhostButton({
    required this.label,
    required this.icon,
    required this.color,
    required this.onTap,
    this.compact = false,
  });

  final String label;
  final IconData icon;
  final Color color;
  final VoidCallback onTap;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        padding: EdgeInsets.symmetric(
          vertical: 13,
          horizontal: compact ? 13 : 8,
        ),
        decoration: BoxDecoration(
          color: color.withOpacity(0.08),
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: color.withOpacity(0.25), width: 1),
        ),
        child: compact
            ? Icon(icon, color: color, size: 20)
            : Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(icon, color: color, size: 20),
                  const SizedBox(height: 5),
                  Text(
                    label,
                    style: TextStyle(
                      color: color,
                      fontSize: 12,
                      fontWeight: FontWeight.w700,
                      letterSpacing: 0.2,
                    ),
                  ),
                ],
              ),
      ),
    );
  }
}