import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:file_picker/file_picker.dart';
import 'package:media_kit/media_kit.dart';
import 'package:flutter_sound/flutter_sound.dart';
import 'package:path_provider/path_provider.dart';
import 'package:path/path.dart' as p;
import 'package:permission_handler/permission_handler.dart';

// ─── Constants ────────────────────────────────────────────────────────────────

const _kWaveBarCount = 30;
const _kAmplitudePollMs = 60;
const _kVoiceThresholdDb = -28.0;
const _kSilenceThresholdDb = -50.0;

// ─── WhatsApp Colors ──────────────────────────────────────────────────────────

const _kWaBg = Color(0xFF0B141A);
const _kWaAppBar = Color(0xFF1F2C34);
const _kWaBubbleA = Color(0xFF1E2D35);
const _kWaBubbleB = Color(0xFF005C4B);
const _kWaGreen = Color(0xFF00A884);
const _kWaGreenLight = Color(0xFF25D366);
const _kWaText = Color(0xFFE9EDF0);
const _kWaSubtext = Color(0xFF8696A0);
const _kWaDivider = Color(0xFF222D35);
const _kWaRed = Color(0xFFEF5350);
const _kWaAmber = Color(0xFFFFA726);
const _kWaHintBg = Color(0xFF2A3942);

// ─── SRT Model ────────────────────────────────────────────────────────────────

enum Speaker { a, b, unknown }

class SrtEntry {
  final int index;
  final Duration start;
  final Duration end;
  final Speaker speaker;
  final String text;
  const SrtEntry({
    required this.index,
    required this.start,
    required this.end,
    required this.speaker,
    required this.text,
  });
}

// ─── SRT Parse Result ─────────────────────────────────────────────────────────

/// Holds parsed entries plus the two raw speaker labels found in the file.
/// e.g. labelA = "D", labelB = "A" for a file using "D:" and "A:" prefixes.
class SrtParseResult {
  final List<SrtEntry> entries;
  final String labelA; // first speaker found  → Speaker.a (plays)
  final String labelB; // second speaker found → Speaker.b (you record)
  const SrtParseResult({
    required this.entries,
    required this.labelA,
    required this.labelB,
  });
}

// ─── SRT Parser ───────────────────────────────────────────────────────────────

/// Scans every text line and returns unique "WORD:" prefixes in order of
/// first appearance. Pattern: starts with word-chars then colon + space/end.
List<String> _detectLabels(String content) {
  final seen = <String>[];
  final re = RegExp(r'^([A-Za-z0-9_\-]+):\s*');
  for (final line in content.split('\n')) {
    final m = re.firstMatch(line.trim());
    if (m != null) {
      final label = m.group(1)!;
      if (!seen.contains(label)) seen.add(label);
    }
  }
  return seen;
}

/// Parses the SRT content, auto-detecting any two speaker prefixes.
/// The FIRST prefix encountered → Speaker.a
/// The SECOND prefix encountered → Speaker.b
/// All others → Speaker.unknown (excluded later)
SrtParseResult parseSrt(String content) {
  const String labelA = 'A';  // plays audio
  const String labelB = 'D';  // you record

  final blocks = content.trim().split(RegExp(r'\n\s*\n')); 
  final entries = <SrtEntry>[];

  for (final block in blocks) {
    final lines = block.trim().split('\n');
    if (lines.length < 3) continue;
    final index = int.tryParse(lines[0].trim()) ?? 0;
    final timeParts = lines[1].split('-->');
    if (timeParts.length != 2) continue;
    final start = _parseDuration(timeParts[0].trim());
    final end = _parseDuration(timeParts[1].trim());
    final textLine = lines.sublist(2).join(' ').trim();

    Speaker speaker = Speaker.unknown;
    String text = textLine;

    if (textLine.startsWith('$labelA:')) {
      speaker = Speaker.a;
      text = textLine.substring(labelA.length + 1).trim();
    } else if (textLine.startsWith('$labelB:')) {
      speaker = Speaker.b;
      text = textLine.substring(labelB.length + 1).trim();
    }

    entries.add(SrtEntry(
      index: index,
      start: start,
      end: end,
      speaker: speaker,
      text: text,
    ));
  }

  return SrtParseResult(entries: entries, labelA: labelA, labelB: labelB);
}

Duration _parseDuration(String s) {
  final parts = s.split(':');
  if (parts.length != 3) return Duration.zero;
  final h = int.tryParse(parts[0]) ?? 0;
  final m = int.tryParse(parts[1]) ?? 0;
  final secMs = parts[2].split(',');
  final sec = int.tryParse(secMs[0]) ?? 0;
  final ms = int.tryParse(secMs.length > 1 ? secMs[1] : '0') ?? 0;
  return Duration(hours: h, minutes: m, seconds: sec, milliseconds: ms);
}

// ─── Merged Turn Model ────────────────────────────────────────────────────────

class ConversationTurn {
  final Speaker speaker;
  final List<SrtEntry> entries;
  ConversationTurn({required this.speaker, required this.entries});

  Duration get start => entries.first.start;
  Duration get end => entries.last.end;
  String get hintText => entries.map((e) => e.text).join(' ');
}

List<ConversationTurn> buildTurns(List<SrtEntry> entries) {
  if (entries.isEmpty) return [];
  final turns = <ConversationTurn>[];
  Speaker curSpeaker = entries.first.speaker;
  List<SrtEntry> group = [entries.first];

  for (int i = 1; i < entries.length; i++) {
    final e = entries[i];
    if (e.speaker == curSpeaker) {
      group.add(e);
    } else {
      turns.add(ConversationTurn(
          speaker: curSpeaker, entries: List.unmodifiable(group)));
      group = [e];
      curSpeaker = e.speaker;
    }
  }
  turns.add(ConversationTurn(
      speaker: curSpeaker, entries: List.unmodifiable(group)));
  return turns;
}

// ─── Chat Message Model ───────────────────────────────────────────────────────

enum MsgStatus { pending, playing, recorded, done }

class ChatMessage {
  final ConversationTurn turn;
  MsgStatus status;
  String? recordingPath;
  bool hintVisible;

  ChatMessage({
    required this.turn,
    this.status = MsgStatus.pending,
    this.recordingPath,
    this.hintVisible = false,
  });
}

// ─── App State ────────────────────────────────────────────────────────────────

enum _AppState { setup, playingA, waitingForUser, recording, playback, done }

// ─── Main Screen ──────────────────────────────────────────────────────────────

class ConversationPracticeScreen extends StatefulWidget {
  const ConversationPracticeScreen({super.key});
  @override
  State<ConversationPracticeScreen> createState() =>
      _ConversationPracticeScreenState();
}

class _ConversationPracticeScreenState
    extends State<ConversationPracticeScreen> with TickerProviderStateMixin {

  // ── Speaker names ─────────────────────────────────────────────────────────
  // Pre-filled from SRT on load; user can freely edit them.
  final TextEditingController _speakerANameCtrl =
      TextEditingController(text: 'Person A');
  final TextEditingController _speakerBNameCtrl =
      TextEditingController(text: 'You');

  String get _speakerAName => _speakerANameCtrl.text.trim().isEmpty
      ? 'Person A'
      : _speakerANameCtrl.text.trim();
  String get _speakerBName => _speakerBNameCtrl.text.trim().isEmpty
      ? 'You'
      : _speakerBNameCtrl.text.trim();

  // Raw SRT labels (shown as chip labels next to name fields)
  String _rawLabelA = '';
  String _rawLabelB = '';

  // ── Files ──────────────────────────────────────────────────────────────────
  String? _videoPath;
  String? _srtPath;
  List<SrtEntry> _entries = [];
  List<ConversationTurn> _turns = [];

  // ── Audio playback (media_kit) ────────────────────────────────────────────
  late final Player _player;
  Timer? _advanceTimer;
  bool _playerInitialized = false;

  // ── Recording ──────────────────────────────────────────────────────────────
  final FlutterSoundRecorder _recorder = FlutterSoundRecorder();
  bool _recorderReady = false;
  bool _isCurrentlyRecording = false;

  final FlutterSoundPlayer _audioPlayer = FlutterSoundPlayer();
  bool _audioPlayerReady = false;
  bool _isCurrentlyPlayingBack = false;

  StreamSubscription<RecordingDisposition>? _recorderSub;

  // ── Amplitude ──────────────────────────────────────────────────────────────
  double _currentDb = _kSilenceThresholdDb;
  final List<double> _waveHistory = List.filled(_kWaveBarCount, 0.0);
  bool _voiceDetected = false;

  // ── State ──────────────────────────────────────────────────────────────────
  _AppState _state = _AppState.setup;
  int _currentIndex = 0;
  final List<ChatMessage> _messages = [];
  final ScrollController _scrollCtrl = ScrollController();

  // ── Mic animation ─────────────────────────────────────────────────────────
  late AnimationController _scaleCtrl;
  late Animation<double> _scaleAnim;

  // ── Overlapping-press guard ────────────────────────────────────────────────
  bool _micLocked = false;

  // ─────────────────────────────────────────────────────────────────────────
  @override
  void initState() {
    super.initState();
    _player = Player();
    _initRecorder();
    _initAudioPlayer();

    _scaleCtrl = AnimationController(
        vsync: this, duration: const Duration(milliseconds: 120));
    _scaleAnim = Tween<double>(begin: 1.0, end: 0.88).animate(
        CurvedAnimation(parent: _scaleCtrl, curve: Curves.easeInOut));
  }

  Future<void> _initRecorder() async {
    try {
      await _recorder.openRecorder();
      await _recorder.setSubscriptionDuration(
          const Duration(milliseconds: _kAmplitudePollMs));
      if (mounted) setState(() => _recorderReady = true);
    } catch (e) {
      debugPrint('Recorder init error: $e');
    }
  }

  Future<void> _initAudioPlayer() async {
    try {
      await _audioPlayer.openPlayer();
      if (mounted) setState(() => _audioPlayerReady = true);
    } catch (e) {
      debugPrint('AudioPlayer init error: $e');
    }
  }

  @override
  void dispose() {
    _advanceTimer?.cancel();
    _player.dispose();
    _stopAmplitudePolling();
    if (_recorderReady) {
      if (_isCurrentlyRecording) _recorder.stopRecorder().catchError((_) {});
      _recorder.closeRecorder();
    }
    if (_audioPlayerReady) {
      if (_isCurrentlyPlayingBack)
        _audioPlayer.stopPlayer().catchError((_) {});
      _audioPlayer.closePlayer();
    }
    _scaleCtrl.dispose();
    _scrollCtrl.dispose();
    _speakerANameCtrl.dispose();
    _speakerBNameCtrl.dispose();
    super.dispose();
  }

  // ── Amplitude ──────────────────────────────────────────────────────────────

  void _startAmplitudePolling() {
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
      setState(() {
        _currentDb = db;
        _voiceDetected = db > _kVoiceThresholdDb;
      });
    });
  }

  void _stopAmplitudePolling() {
    _recorderSub?.cancel();
    _recorderSub = null;
  }

  // ── File picking ───────────────────────────────────────────────────────────

  Future<void> _pickAudio() async {
    final result = await FilePicker.platform
        .pickFiles(type: FileType.any, allowMultiple: false);
    if (result != null && result.files.single.path != null) {
      setState(() => _videoPath = result.files.single.path);
    }
  }

  Future<void> _pickSrt() async {
    final result = await FilePicker.platform.pickFiles(
      type: FileType.custom,
      allowedExtensions: ['srt'],
      allowMultiple: false,
    );
    if (result == null || result.files.single.path == null) return;

    final path = result.files.single.path!;
    try {
      final content = await File(path).readAsString();
      final parsed = parseSrt(content);

      // Only keep the two detected speakers; drop unknowns
      final validEntries =
          parsed.entries.where((e) => e.speaker != Speaker.unknown).toList();
      final turns = buildTurns(validEntries);

      if (turns.isEmpty) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
            content: Text(
                'No speaker prefixes found. Use "Name: text" format in your SRT.'),
          ));
        }
        return;
      }

      setState(() {
        _srtPath = path;
        _entries = parsed.entries;
        _turns = turns;
        _rawLabelA = parsed.labelA;
        _rawLabelB = parsed.labelB;
        // Pre-fill editable name fields with the SRT labels.
        // The user can change them to anything they like.
        _speakerANameCtrl.text = parsed.labelA;
        _speakerBNameCtrl.text = parsed.labelB;
      });
    } catch (e) {
      debugPrint('SRT parse error: $e');
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('Failed to read SRT file.')));
      }
    }
  }

  // ── Session ────────────────────────────────────────────────────────────────

  Future<void> _startSession() async {
    if (_videoPath == null || _turns.isEmpty) return;
    FocusScope.of(context).unfocus();

    try {
      if (_playerInitialized) await _player.stop();
      await _player.open(Media(_videoPath!));
      await _player.pause();
      _playerInitialized = true;
    } catch (e) {
      debugPrint('Player open error: $e');
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text('Failed to open media file: $e')));
      }
      return;
    }

    if (!mounted) return;
    setState(() {
      _state = _AppState.waitingForUser;
      _currentIndex = 0;
      _messages.clear();
    });
    _processCurrentTurn();
  }

  void _processCurrentTurn() {
    if (!mounted) return;
    if (_currentIndex >= _turns.length) {
      setState(() => _state = _AppState.done);
      return;
    }
    final turn = _turns[_currentIndex];
    final msg = ChatMessage(turn: turn);
    setState(() => _messages.add(msg));
    _scrollToBottom();

    if (turn.speaker == Speaker.a) {
      _playATurn(turn, msg);
    } else {
      setState(() {
        _state = _AppState.waitingForUser;
        msg.status = MsgStatus.pending;
        msg.hintVisible = true;
      });
    }
  }

  Future<void> _playATurn(ConversationTurn turn, ChatMessage msg) async {
    if (!mounted) return;
    setState(() {
      _state = _AppState.playingA;
      msg.status = MsgStatus.playing;
    });

    try {
      await _player.seek(turn.start);
      await _player.play();
    } catch (e) {
      debugPrint('Playback error: $e');
      if (!mounted) return;
      setState(() => msg.status = MsgStatus.done);
      _currentIndex++;
      _processCurrentTurn();
      return;
    }

    final duration = turn.end - turn.start;
    _advanceTimer?.cancel();
    _advanceTimer =
        Timer(duration + const Duration(milliseconds: 200), () async {
      if (!mounted) return;
      try { await _player.pause(); } catch (_) {}
      if (!mounted) return;
      setState(() => msg.status = MsgStatus.done);
      _currentIndex++;
      _processCurrentTurn();
    });
  }

  // ── Recording ──────────────────────────────────────────────────────────────

  Future<void> _onMicDown() async {
    if (_micLocked) return;
    if (_state != _AppState.waitingForUser) return;
    if (!_recorderReady) return;

    final status = await Permission.microphone.request();
    if (!status.isGranted) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('Microphone permission denied.')));
      }
      return;
    }

    _micLocked = true;
    HapticFeedback.heavyImpact();
    _scaleCtrl.forward();

    final dir = await getTemporaryDirectory();
    final recPath =
        p.join(dir.path, 'rec_${DateTime.now().millisecondsSinceEpoch}.aac');

    if (!mounted) { _micLocked = false; return; }

    final msg = _messages.last;
    msg.recordingPath = recPath;

    try {
      await _recorder.startRecorder(toFile: recPath, codec: Codec.aacADTS);
      _isCurrentlyRecording = true;
      _startAmplitudePolling();
      if (!mounted) {
        await _recorder.stopRecorder().catchError((_) {});
        _isCurrentlyRecording = false;
        _micLocked = false;
        return;
      }
      setState(() {
        _state = _AppState.recording;
        msg.status = MsgStatus.pending;
      });
    } catch (e) {
      debugPrint('Start recorder error: $e');
      _isCurrentlyRecording = false;
      _micLocked = false;
    }
  }

  Future<void> _onMicUp() async {
    if (_state != _AppState.recording) {
      _micLocked = false;
      _scaleCtrl.reverse();
      return;
    }

    HapticFeedback.lightImpact();
    _scaleCtrl.reverse();
    _stopAmplitudePolling();

    try { await _recorder.stopRecorder(); } catch (e) {
      debugPrint('Stop recorder error: $e');
    }
    _isCurrentlyRecording = false;
    _micLocked = false;

    if (!mounted) return;
    final msg = _messages.last;
    final file = msg.recordingPath != null ? File(msg.recordingPath!) : null;

    if (file == null || !file.existsSync() || await file.length() == 0) {
      if (!mounted) return;
      setState(() {
        _state = _AppState.waitingForUser;
        msg.status = MsgStatus.pending;
      });
      return;
    }

    if (!mounted) return;
    setState(() {
      _state = _AppState.playback;
      msg.status = MsgStatus.recorded;
    });
    await _startPlayback(msg);
  }

  Future<void> _startPlayback(ChatMessage msg) async {
    if (!_audioPlayerReady || msg.recordingPath == null) return;
    if (_isCurrentlyPlayingBack) {
      try { await _audioPlayer.stopPlayer(); } catch (_) {}
      _isCurrentlyPlayingBack = false;
    }
    if (!mounted) return;

    try {
      _isCurrentlyPlayingBack = true;
      await _audioPlayer.startPlayer(
        fromURI: msg.recordingPath!,
        codec: Codec.aacADTS,
        whenFinished: () {
          _isCurrentlyPlayingBack = false;
          if (mounted) {
            setState(() {
              _state = _AppState.done;
              msg.status = MsgStatus.done;
            });
          }
        },
      );
    } catch (e) {
      _isCurrentlyPlayingBack = false;
      debugPrint('Playback error: $e');
      if (mounted) {
        setState(() {
          _state = _AppState.done;
          msg.status = MsgStatus.done;
        });
      }
    }
  }

  Future<void> _acceptAndAdvance() async {
    await _safeStopPlayback();
    if (!mounted) return;
    _currentIndex++;
    _processCurrentTurn();
  }

  Future<void> _redoRecording() async {
    await _safeStopPlayback();
    if (!mounted) return;
    final msg = _messages.last;
    if (msg.recordingPath != null) {
      try {
        final f = File(msg.recordingPath!);
        if (f.existsSync()) await f.delete();
      } catch (_) {}
      msg.recordingPath = null;
    }
    setState(() {
      _state = _AppState.waitingForUser;
      msg.status = MsgStatus.pending;
      msg.hintVisible = true;
    });
  }

  Future<void> _replayRecording() async {
    final msg = _messages.last;
    if (msg.recordingPath == null) return;
    await _safeStopPlayback();
    if (!mounted) return;
    setState(() => _state = _AppState.playback);
    await _startPlayback(msg);
  }

  Future<void> _safeStopPlayback() async {
    if (_isCurrentlyPlayingBack) {
      try { await _audioPlayer.stopPlayer(); } catch (_) {}
      _isCurrentlyPlayingBack = false;
    }
  }

  Future<void> _replayASegment(ChatMessage msg) async {
    if (_state == _AppState.playingA) return;
    _advanceTimer?.cancel();
    try {
      await _player.seek(msg.turn.start);
      await _player.play();
    } catch (e) { debugPrint('Replay A error: $e'); return; }

    setState(() => msg.status = MsgStatus.playing);
    _advanceTimer =
        Timer(msg.turn.end - msg.turn.start + const Duration(milliseconds: 200),
            () async {
      try { await _player.pause(); } catch (_) {}
      if (mounted) setState(() => msg.status = MsgStatus.done);
    });
  }

  Future<void> _replaySpecificRecording(ChatMessage msg) async {
    if (msg.recordingPath == null) return;
    await _safeStopPlayback();
    if (!mounted) return;
    _isCurrentlyPlayingBack = true;
    try {
      await _audioPlayer.startPlayer(
        fromURI: msg.recordingPath!,
        codec: Codec.aacADTS,
        whenFinished: () {
          _isCurrentlyPlayingBack = false;
          if (mounted) setState(() {});
        },
      );
      setState(() {});
    } catch (e) {
      _isCurrentlyPlayingBack = false;
      debugPrint('Replay recording error: $e');
    }
  }

  void _resetSession() {
    _advanceTimer?.cancel();
    _stopAmplitudePolling();
    _micLocked = false;

    if (_isCurrentlyRecording) {
      _recorder.stopRecorder().catchError((_) {});
      _isCurrentlyRecording = false;
    }
    if (_isCurrentlyPlayingBack) {
      _audioPlayer.stopPlayer().catchError((_) {});
      _isCurrentlyPlayingBack = false;
    }
    _player.pause().catchError((_) {});

    setState(() {
      _state = _AppState.setup;
      _currentIndex = 0;
      _messages.clear();
    });
  }

  void _scrollToBottom() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_scrollCtrl.hasClients) {
        _scrollCtrl.animateTo(
          _scrollCtrl.position.maxScrollExtent + 200,
          duration: const Duration(milliseconds: 300),
          curve: Curves.easeOut,
        );
      }
    });
  }

  // ─────────────────────────────────────────────────────────────────────────
  // Build
  // ─────────────────────────────────────────────────────────────────────────

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: _kWaBg,
      body: _state == _AppState.setup ? _buildSetup() : _buildChat(),
    );
  }

  // ─────────────────────────────────────────────────────────────────────────
  // Setup Screen
  // ─────────────────────────────────────────────────────────────────────────

  Widget _buildSetup() {
    final aTurns = _turns.where((t) => t.speaker == Speaker.a).length;
    final bTurns = _turns.where((t) => t.speaker == Speaker.b).length;
    final ready = _videoPath != null && _turns.isNotEmpty;

    return SafeArea(
      child: Column(
        children: [
          // ── AppBar ────────────────────────────────────────────────────────
          Container(
            color: _kWaAppBar,
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
            child: Row(
              children: [
                const CircleAvatar(
                  radius: 20,
                  backgroundColor: _kWaGreen,
                  child: Icon(Icons.forum_rounded, color: Colors.white, size: 20),
                ),
                const SizedBox(width: 12),
                Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text('Conversation Practice',
                        style: TextStyle(
                            color: _kWaText,
                            fontWeight: FontWeight.w600,
                            fontSize: 16)),
                    Text('Set up a new session',
                        style: TextStyle(color: _kWaSubtext, fontSize: 12)),
                  ],
                ),
              ],
            ),
          ),

          Expanded(
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(20),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const SizedBox(height: 12),

                  // ── File pickers ──────────────────────────────────────────
                  _WaPickCard(
                    icon: Icons.audio_file_rounded,
                    label: 'Audio / Video File',
                    subtitle: 'Audio track will be used',
                    value: _videoPath != null ? p.basename(_videoPath!) : null,
                    onTap: _pickAudio,
                  ),
                  const SizedBox(height: 12),
                  _WaPickCard(
                    icon: Icons.subtitles_rounded,
                    label: 'SRT File',
                    subtitle: _turns.isNotEmpty
                        ? '$aTurns $_speakerAName turns  •  $bTurns $_speakerBName turns'
                        : 'Any "Name: text" speaker format',
                    value: _srtPath != null ? p.basename(_srtPath!) : null,
                    onTap: _pickSrt,
                  ),

                  const SizedBox(height: 16),

                  // ── Speaker Name Editor ───────────────────────────────────
                  Container(
                    padding: const EdgeInsets.all(16),
                    decoration: BoxDecoration(
                      color: _kWaAppBar,
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(color: _kWaDivider),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            const Icon(Icons.badge_outlined,
                                color: _kWaSubtext, size: 18),
                            const SizedBox(width: 8),
                            const Text('Speaker Names',
                                style: TextStyle(
                                    color: _kWaText,
                                    fontSize: 14,
                                    fontWeight: FontWeight.w600)),
                            if (_rawLabelA.isNotEmpty) ...[
                              const SizedBox(width: 8),
                              Text('(auto-filled from SRT)',
                                  style: TextStyle(
                                      color: _kWaSubtext.withOpacity(0.6),
                                      fontSize: 11)),
                            ],
                          ],
                        ),
                        const SizedBox(height: 4),
                        Text(
                          'Names are pre-filled from the SRT prefixes. Edit freely — they replace the labels everywhere in the session.',
                          style: TextStyle(
                              color: _kWaSubtext.withOpacity(0.7),
                              fontSize: 12,
                              height: 1.4),
                        ),
                        const SizedBox(height: 14),

                        _SpeakerNameRow(
                          chipLabel: _rawLabelA.isNotEmpty ? _rawLabelA : 'A',
                          chipColor: _kWaGreenLight,
                          chipBg: _kWaBubbleA,
                          controller: _speakerANameCtrl,
                          hint: 'Speaker A name',
                          role: 'plays audio (you listen)',
                        ),
                        const SizedBox(height: 10),
                        _SpeakerNameRow(
                          chipLabel: _rawLabelB.isNotEmpty ? _rawLabelB : 'B',
                          chipColor: Colors.white70,
                          chipBg: _kWaBubbleB,
                          controller: _speakerBNameCtrl,
                          hint: 'Speaker B name',
                          role: 'your role (you record)',
                        ),
                      ],
                    ),
                  ),

                  const SizedBox(height: 20),

                  // ── Format hint ───────────────────────────────────────────
                  Align(
                    alignment: Alignment.centerLeft,
                    child: Container(
                      constraints: const BoxConstraints(maxWidth: 310),
                      padding: const EdgeInsets.all(14),
                      decoration: const BoxDecoration(
                        color: _kWaBubbleA,
                        borderRadius: BorderRadius.only(
                          topLeft: Radius.circular(4),
                          topRight: Radius.circular(18),
                          bottomLeft: Radius.circular(18),
                          bottomRight: Radius.circular(18),
                        ),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: const [
                          Text('SRT format — any prefix works',
                              style: TextStyle(
                                  color: _kWaGreenLight,
                                  fontWeight: FontWeight.w700,
                                  fontSize: 12)),
                          SizedBox(height: 6),
                          Text(
                            '1\n00:00:01,000 --> 00:00:04,000\n'
                            'Vanessa: Hello!\n\n'
                            '2\n00:00:05,000 --> 00:00:08,000\n'
                            'Dan: Hi there!\n\n'
                            'First prefix found → Speaker A (plays)\n'
                            'Second prefix found → Speaker B (you record)',
                            style: TextStyle(
                                color: _kWaSubtext,
                                fontSize: 12,
                                fontFamily: 'monospace',
                                height: 1.5),
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),

          // ── Start button ──────────────────────────────────────────────────
          Container(
            color: _kWaAppBar,
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
            child: GestureDetector(
              onTap: ready ? _startSession : null,
              child: Container(
                padding: const EdgeInsets.symmetric(vertical: 14),
                decoration: BoxDecoration(
                  color: ready ? _kWaGreen : _kWaGreen.withOpacity(0.3),
                  borderRadius: BorderRadius.circular(30),
                ),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Icon(Icons.play_arrow_rounded,
                        color: ready ? Colors.white : Colors.white38, size: 22),
                    const SizedBox(width: 8),
                    Text('Start Practice',
                        style: TextStyle(
                            color: ready ? Colors.white : Colors.white38,
                            fontWeight: FontWeight.w700,
                            fontSize: 16)),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  // ─────────────────────────────────────────────────────────────────────────
  // Chat UI
  // ─────────────────────────────────────────────────────────────────────────

  Widget _buildChat() {
    return Column(
      children: [
        SafeArea(
          bottom: false,
          child: Container(
            color: _kWaAppBar,
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 10),
            child: Row(
              children: [
                IconButton(
                  onPressed: _resetSession,
                  icon: const Icon(Icons.arrow_back, color: _kWaText, size: 22),
                ),
                CircleAvatar(
                  radius: 18,
                  backgroundColor: const Color(0xFF2A3942),
                  child: Text(
                    _speakerAName.isNotEmpty
                        ? _speakerAName[0].toUpperCase()
                        : 'A',
                    style: const TextStyle(
                        color: _kWaGreenLight,
                        fontWeight: FontWeight.bold,
                        fontSize: 14),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(_speakerAName,
                          style: const TextStyle(
                              color: _kWaText,
                              fontWeight: FontWeight.w600,
                              fontSize: 15)),
                      Text(_stateSubtitle,
                          style: const TextStyle(
                              color: _kWaSubtext, fontSize: 12)),
                    ],
                  ),
                ),
                Text(
                  '${_currentIndex.clamp(0, _totalTurns)} / $_totalTurns',
                  style: const TextStyle(color: _kWaSubtext, fontSize: 13),
                ),
                const SizedBox(width: 8),
              ],
            ),
          ),
        ),
        Expanded(
          child: Stack(children: [
            Container(color: const Color(0xFF0B141A)),
            ListView.builder(
              controller: _scrollCtrl,
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              itemCount: _messages.length,
              itemBuilder: (_, i) => _buildMessageBubble(_messages[i]),
            ),
          ]),
        ),
        _buildInputBar(),
      ],
    );
  }

  int get _totalTurns => _turns.length;

  String get _stateSubtitle => switch (_state) {
        _AppState.playingA => '🔊 playing…',
        _AppState.waitingForUser => 'your turn',
        _AppState.recording => '🎙 recording…',
        _AppState.playback => '▶ playing back…',
        _AppState.done =>
          _currentIndex >= _totalTurns ? 'session complete' : 'review your answer',
        _ => 'online',
      };

  // ── Message Bubble ────────────────────────────────────────────────────────

  Widget _buildMessageBubble(ChatMessage msg) {
    final isA = msg.turn.speaker == Speaker.a;
    final isLastMsg = msg == _messages.last;

    return Padding(
      padding: EdgeInsets.only(
          top: 3, bottom: 3, left: isA ? 0 : 60, right: isA ? 60 : 0),
      child: Align(
        alignment: isA ? Alignment.centerLeft : Alignment.centerRight,
        child: Column(
          crossAxisAlignment:
              isA ? CrossAxisAlignment.start : CrossAxisAlignment.end,
          children: [
            GestureDetector(
              onTap: isA && msg.status == MsgStatus.done
                  ? () => _replayASegment(msg)
                  : !isA && msg.recordingPath != null
                      ? () => _replaySpecificRecording(msg)
                      : null,
              child: Container(
                constraints: const BoxConstraints(maxWidth: 280),
                decoration: BoxDecoration(
                  color: isA ? _kWaBubbleA : _kWaBubbleB,
                  borderRadius: BorderRadius.only(
                    topLeft: Radius.circular(isA ? 4 : 18),
                    topRight: Radius.circular(isA ? 18 : 4),
                    bottomLeft: const Radius.circular(18),
                    bottomRight: const Radius.circular(18),
                  ),
                ),
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                child: Column(
                  crossAxisAlignment:
                      isA ? CrossAxisAlignment.start : CrossAxisAlignment.end,
                  children: [
                    // Display the editable name, not the raw SRT label
                    Text(
                      isA ? _speakerAName : _speakerBName,
                      style: TextStyle(
                          color: isA ? _kWaGreenLight : Colors.white70,
                          fontSize: 12,
                          fontWeight: FontWeight.w700),
                    ),
                    const SizedBox(height: 4),
                    _buildBubbleContent(msg),
                    const SizedBox(height: 4),
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(_formatDuration(msg.turn.start),
                            style: const TextStyle(
                                color: _kWaSubtext, fontSize: 11)),
                        if (!isA && msg.status == MsgStatus.done) ...[
                          const SizedBox(width: 4),
                          const Icon(Icons.done_all_rounded,
                              size: 14, color: Color(0xFF53BDEB)),
                        ],
                      ],
                    ),
                  ],
                ),
              ),
            ),

            if (!isA)
              AnimatedCrossFade(
                firstChild: const SizedBox.shrink(),
                secondChild: _buildHintPanel(msg, isLastMsg),
                crossFadeState: msg.hintVisible
                    ? CrossFadeState.showSecond
                    : CrossFadeState.showFirst,
                duration: const Duration(milliseconds: 250),
              ),
          ],
        ),
      ),
    );
  }

  Widget _buildHintPanel(ChatMessage msg, bool isLastMsg) {
    return Container(
      constraints: const BoxConstraints(maxWidth: 280),
      margin: const EdgeInsets.only(top: 4),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: _kWaHintBg,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: _kWaGreen.withOpacity(0.3)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(Icons.lightbulb_outline_rounded,
                  color: _kWaAmber, size: 13),
              const SizedBox(width: 5),
              Text(
                msg.turn.entries.length > 1
                    ? 'Your lines (${msg.turn.entries.length} parts merged)'
                    : 'Your line',
                style: const TextStyle(
                    color: _kWaAmber, fontSize: 11, fontWeight: FontWeight.w700),
              ),
              const Spacer(),
              GestureDetector(
                onTap: () => setState(() => msg.hintVisible = false),
                child: const Icon(Icons.visibility_off_outlined,
                    color: _kWaSubtext, size: 14),
              ),
            ],
          ),
          const SizedBox(height: 6),
          ...msg.turn.entries.asMap().entries.map((entry) {
            final i = entry.key;
            final e = entry.value;
            return Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (i > 0)
                  Divider(
                      color: _kWaSubtext.withOpacity(0.2),
                      height: 10,
                      thickness: 0.5),
                if (msg.turn.entries.length > 1)
                  Text('Part ${i + 1}  (${_formatDuration(e.start)})',
                      style: TextStyle(
                          color: _kWaSubtext.withOpacity(0.6), fontSize: 10)),
                Text(e.text,
                    style: const TextStyle(
                        color: _kWaText, fontSize: 13, height: 1.4)),
              ],
            );
          }),
        ],
      ),
    );
  }

  Widget _buildBubbleContent(ChatMessage msg) {
    final isA = msg.turn.speaker == Speaker.a;

    if (isA) {
      return Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          AnimatedSwitcher(
            duration: const Duration(milliseconds: 200),
            child: Icon(
              msg.status == MsgStatus.playing
                  ? Icons.pause_circle_filled_rounded
                  : Icons.play_circle_filled_rounded,
              key: ValueKey(msg.status),
              color: _kWaGreen,
              size: 32,
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _StaticWaveform(active: msg.status == MsgStatus.playing),
                const SizedBox(height: 4),
                Text(
                  msg.turn.entries.length > 1
                      ? '${msg.turn.entries.length} lines • ${_durationLabel(msg.turn.end - msg.turn.start)}'
                      : _durationLabel(msg.turn.end - msg.turn.start),
                  style: const TextStyle(color: _kWaSubtext, fontSize: 11),
                ),
              ],
            ),
          ),
        ],
      );
    }

    if (msg.status == MsgStatus.pending &&
        _state == _AppState.recording &&
        msg == _messages.last) {
      return _LiveMiniWaveform(
          waveHistory: List.unmodifiable(_waveHistory),
          voiceDetected: _voiceDetected);
    }

    if (msg.recordingPath != null) {
      return Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            _state == _AppState.playback && msg == _messages.last
                ? Icons.pause_circle_filled_rounded
                : Icons.play_circle_filled_rounded,
            color: Colors.white70,
            size: 32,
          ),
          const SizedBox(width: 8),
          const _StaticWaveform(active: false, color: Colors.white38),
        ],
      );
    }

    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        const Icon(Icons.mic_none_rounded, color: _kWaSubtext, size: 24),
        const SizedBox(width: 8),
        Text(
          _state == _AppState.waitingForUser && msg == _messages.last
              ? 'Hold 🎙 to reply'
              : '…',
          style: const TextStyle(color: _kWaSubtext, fontSize: 14),
        ),
      ],
    );
  }

  // ── Input Bar ─────────────────────────────────────────────────────────────

  Widget _buildInputBar() {
    final isWaiting = _state == _AppState.waitingForUser;
    final isRecording = _state == _AppState.recording;
    final isDone = _state == _AppState.done;
    final isPlayback = _state == _AppState.playback;
    final sessionComplete = _currentIndex >= _totalTurns;

    return Container(
      color: _kWaAppBar,
      child: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
          child: sessionComplete && _state == _AppState.done
              ? _buildDoneBar()
              : isDone
                  ? _buildReviewBar()
                  : isPlayback
                      ? _buildPlaybackBar()
                      : isWaiting || isRecording
                          ? _buildMicBar()
                          : _buildWaitingBar(),
        ),
      ),
    );
  }

  Widget _buildWaitingBar() {
    return Row(children: [
      Expanded(
        child: Container(
          height: 48,
          decoration: BoxDecoration(
              color: const Color(0xFF2A3942),
              borderRadius: BorderRadius.circular(24)),
          alignment: Alignment.center,
          child: Text('$_speakerAName is speaking…',
              style: const TextStyle(color: _kWaSubtext, fontSize: 14)),
        ),
      ),
    ]);
  }

  Widget _buildMicBar() {
    final isRecording = _state == _AppState.recording;
    final micColor =
        isRecording ? (_voiceDetected ? _kWaGreenLight : _kWaRed) : _kWaGreen;
    final canToggleHint =
        _messages.isNotEmpty && _messages.last.turn.speaker == Speaker.b;

    return Row(
      children: [
        if (canToggleHint) ...[
          GestureDetector(
            onTap: () => setState(
                () => _messages.last.hintVisible = !_messages.last.hintVisible),
            child: Container(
              width: 48,
              height: 48,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: _messages.last.hintVisible
                    ? _kWaAmber.withOpacity(0.15)
                    : const Color(0xFF2A3942),
                border: Border.all(
                  color: _messages.last.hintVisible
                      ? _kWaAmber.withOpacity(0.5)
                      : Colors.transparent,
                ),
              ),
              child: Icon(
                _messages.last.hintVisible
                    ? Icons.visibility_off_outlined
                    : Icons.lightbulb_outline_rounded,
                color: _messages.last.hintVisible ? _kWaAmber : _kWaSubtext,
                size: 20,
              ),
            ),
          ),
          const SizedBox(width: 8),
        ],
        Expanded(
          child: Container(
            height: 48,
            decoration: BoxDecoration(
                color: const Color(0xFF2A3942),
                borderRadius: BorderRadius.circular(24)),
            alignment: Alignment.center,
            child: isRecording
                ? Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      _BlinkDot(color: _kWaRed),
                      const SizedBox(width: 8),
                      Text(
                        _voiceDetected
                            ? 'Voice detected — lift to stop'
                            : 'Recording… lift to stop',
                        style:
                            const TextStyle(color: _kWaSubtext, fontSize: 13),
                      ),
                    ],
                  )
                : const Text('Hold 🎙 to record your reply',
                    style: TextStyle(color: _kWaSubtext, fontSize: 14)),
          ),
        ),
        const SizedBox(width: 8),
        // ── Pointer-level listener for true press-and-hold ────────────────
        Listener(
          onPointerDown: (_) => _onMicDown(),
          onPointerUp: (_) => _onMicUp(),
          onPointerCancel: (_) => _onMicUp(),
          child: AnimatedBuilder(
            animation: _scaleAnim,
            builder: (_, __) => Transform.scale(
              scale: _scaleAnim.value,
              child: AnimatedContainer(
                duration: const Duration(milliseconds: 200),
                width: 52,
                height: 52,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: micColor,
                  boxShadow: isRecording
                      ? [BoxShadow(
                          color: micColor.withOpacity(0.5), blurRadius: 16)]
                      : [],
                ),
                child: Icon(
                  isRecording
                      ? (_voiceDetected
                          ? Icons.mic_rounded
                          : Icons.mic_off_rounded)
                      : Icons.mic_rounded,
                  color: Colors.white,
                  size: 24,
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildPlaybackBar() {
    return Row(
      children: [
        Expanded(
          child: Container(
            height: 48,
            decoration: BoxDecoration(
                color: const Color(0xFF2A3942),
                borderRadius: BorderRadius.circular(24)),
            alignment: Alignment.center,
            child: const Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Icon(Icons.hearing_rounded, color: _kWaGreen, size: 18),
                SizedBox(width: 8),
                Text('Playing your answer…',
                    style: TextStyle(color: _kWaSubtext, fontSize: 14)),
              ],
            ),
          ),
        ),
        const SizedBox(width: 8),
        GestureDetector(
          onTap: () async {
            await _safeStopPlayback();
            if (!mounted) return;
            setState(() {
              _state = _AppState.done;
              _messages.last.status = MsgStatus.done;
            });
          },
          child: Container(
            width: 52,
            height: 52,
            decoration: const BoxDecoration(
                shape: BoxShape.circle, color: Color(0xFF2A3942)),
            child:
                const Icon(Icons.stop_rounded, color: _kWaSubtext, size: 24),
          ),
        ),
      ],
    );
  }

  Widget _buildReviewBar() {
    return Row(
      children: [
        _WaActionBtn(
            icon: Icons.replay_rounded,
            color: _kWaRed,
            label: 'Redo',
            onTap: _redoRecording),
        const SizedBox(width: 8),
        _WaActionBtn(
            icon: Icons.hearing_rounded,
            color: const Color(0xFF53BDEB),
            label: 'Replay',
            onTap: _replayRecording),
        const SizedBox(width: 8),
        Expanded(
          child: GestureDetector(
            onTap: _acceptAndAdvance,
            child: Container(
              height: 52,
              decoration: BoxDecoration(
                  color: _kWaGreen, borderRadius: BorderRadius.circular(26)),
              child: const Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Text('Next',
                      style: TextStyle(
                          color: Colors.white,
                          fontWeight: FontWeight.w700,
                          fontSize: 15)),
                  SizedBox(width: 6),
                  Icon(Icons.arrow_forward_rounded,
                      color: Colors.white, size: 18),
                ],
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildDoneBar() {
    return GestureDetector(
      onTap: _resetSession,
      child: Container(
        height: 52,
        decoration: BoxDecoration(
            color: _kWaGreen, borderRadius: BorderRadius.circular(26)),
        child: const Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(Icons.check_rounded, color: Colors.white, size: 20),
            SizedBox(width: 8),
            Text('Session Complete — Start Again',
                style: TextStyle(
                    color: Colors.white,
                    fontWeight: FontWeight.w700,
                    fontSize: 15)),
          ],
        ),
      ),
    );
  }

  String _formatDuration(Duration d) {
    final m = d.inMinutes.remainder(60).toString().padLeft(2, '0');
    final s = d.inSeconds.remainder(60).toString().padLeft(2, '0');
    return '$m:$s';
  }

  String _durationLabel(Duration d) => '${d.inSeconds}s';
}

// ─────────────────────────────────────────────────────────────────────────────
// Speaker Name Row widget
// ─────────────────────────────────────────────────────────────────────────────

class _SpeakerNameRow extends StatelessWidget {
  const _SpeakerNameRow({
    required this.chipLabel,
    required this.chipColor,
    required this.chipBg,
    required this.controller,
    required this.hint,
    required this.role,
  });
  final String chipLabel;
  final Color chipColor;
  final Color chipBg;
  final TextEditingController controller;
  final String hint;
  final String role;

  @override
  Widget build(BuildContext context) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        // Chip showing the raw SRT label
        Container(
          constraints: const BoxConstraints(minWidth: 40),
          margin: const EdgeInsets.only(top: 10),
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
          decoration: BoxDecoration(
            color: chipBg,
            borderRadius: BorderRadius.circular(8),
            border: Border.all(color: chipColor.withOpacity(0.4)),
          ),
          alignment: Alignment.center,
          child: Text(chipLabel,
              style: TextStyle(
                  color: chipColor,
                  fontWeight: FontWeight.w800,
                  fontSize: 12)),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              TextField(
                controller: controller,
                style: const TextStyle(color: _kWaText, fontSize: 14),
                cursorColor: _kWaGreen,
                decoration: InputDecoration(
                  hintText: hint,
                  hintStyle:
                      const TextStyle(color: _kWaSubtext, fontSize: 14),
                  filled: true,
                  fillColor: const Color(0xFF2A3942),
                  contentPadding: const EdgeInsets.symmetric(
                      horizontal: 14, vertical: 10),
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(10),
                    borderSide: BorderSide.none,
                  ),
                  focusedBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(10),
                    borderSide:
                        const BorderSide(color: _kWaGreen, width: 1.5),
                  ),
                ),
              ),
              const SizedBox(height: 3),
              Text(role,
                  style: TextStyle(
                      color: _kWaSubtext.withOpacity(0.55), fontSize: 11)),
            ],
          ),
        ),
      ],
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Static Waveform
// ─────────────────────────────────────────────────────────────────────────────

class _StaticWaveform extends StatelessWidget {
  const _StaticWaveform({this.active = false, this.color});
  final bool active;
  final Color? color;

  static const _bars = [
    0.3, 0.6, 0.9, 0.5, 0.8, 0.4, 1.0, 0.7, 0.5, 0.85,
    0.3, 0.65, 0.45, 0.9, 0.6,
  ];

  @override
  Widget build(BuildContext context) {
    final baseColor = color ?? (active ? _kWaGreenLight : _kWaSubtext);
    return SizedBox(
      height: 28,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.center,
        children: _bars
            .map((h) => Container(
                  width: 3,
                  height: 28 * h,
                  margin: const EdgeInsets.symmetric(horizontal: 1.5),
                  decoration: BoxDecoration(
                    color: baseColor.withOpacity(active ? 1.0 : 0.5),
                    borderRadius: BorderRadius.circular(2),
                  ),
                ))
            .toList(),
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Live Mini Waveform
// ─────────────────────────────────────────────────────────────────────────────

class _LiveMiniWaveform extends StatelessWidget {
  const _LiveMiniWaveform(
      {required this.waveHistory, required this.voiceDetected});
  final List<double> waveHistory;
  final bool voiceDetected;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: 32,
      width: 160,
      child: CustomPaint(
        painter: _MiniWavePainter(
          history: waveHistory,
          color: voiceDetected ? _kWaGreenLight : _kWaSubtext,
        ),
      ),
    );
  }
}

class _MiniWavePainter extends CustomPainter {
  const _MiniWavePainter({required this.history, required this.color});
  final List<double> history;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final barW = size.width / history.length * 0.55;
    final gap = size.width / history.length * 0.45;
    final cy = size.height / 2;

    for (int i = 0; i < history.length; i++) {
      final v = history[history.length - 1 - i];
      final h = (4 + (size.height - 6) * v).clamp(4.0, size.height);
      final x = i * (barW + gap) + barW / 2;
      final opacity = (1 - i / history.length * 0.7).clamp(0.2, 1.0);
      final paint = Paint()
        ..color = color.withOpacity(opacity)
        ..strokeWidth = barW
        ..strokeCap = StrokeCap.round;
      canvas.drawLine(Offset(x, cy - h / 2), Offset(x, cy + h / 2), paint);
    }
  }

  @override
  bool shouldRepaint(_MiniWavePainter old) => old.history != history;
}

// ─────────────────────────────────────────────────────────────────────────────
// Blinking dot
// ─────────────────────────────────────────────────────────────────────────────

class _BlinkDot extends StatefulWidget {
  const _BlinkDot({required this.color});
  final Color color;
  @override
  State<_BlinkDot> createState() => _BlinkDotState();
}

class _BlinkDotState extends State<_BlinkDot>
    with SingleTickerProviderStateMixin {
  late AnimationController _ctrl;
  @override
  void initState() {
    super.initState();
    _ctrl = AnimationController(
        vsync: this, duration: const Duration(milliseconds: 500))
      ..repeat(reverse: true);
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
        width: 8,
        height: 8,
        decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: widget.color.withOpacity(0.4 + _ctrl.value * 0.6)),
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// WA Pick Card
// ─────────────────────────────────────────────────────────────────────────────

class _WaPickCard extends StatelessWidget {
  const _WaPickCard({
    required this.icon,
    required this.label,
    required this.subtitle,
    required this.value,
    required this.onTap,
  });
  final IconData icon;
  final String label;
  final String subtitle;
  final String? value;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final picked = value != null;
    return GestureDetector(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(
          color: _kWaAppBar,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(
              color: picked ? _kWaGreen.withOpacity(0.5) : _kWaDivider),
        ),
        child: Row(
          children: [
            Container(
              width: 40,
              height: 40,
              decoration: BoxDecoration(
                color: picked
                    ? _kWaGreen.withOpacity(0.15)
                    : const Color(0xFF2A3942),
                shape: BoxShape.circle,
              ),
              child: Icon(picked ? Icons.check_rounded : icon,
                  color: picked ? _kWaGreen : _kWaSubtext, size: 20),
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(label,
                      style: const TextStyle(
                          color: _kWaText,
                          fontSize: 14,
                          fontWeight: FontWeight.w600)),
                  const SizedBox(height: 2),
                  Text(value ?? subtitle,
                      style: TextStyle(
                          color: picked ? _kWaGreenLight : _kWaSubtext,
                          fontSize: 12),
                      overflow: TextOverflow.ellipsis),
                ],
              ),
            ),
            Icon(Icons.chevron_right_rounded,
                color: _kWaSubtext.withOpacity(0.5)),
          ],
        ),
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// WA Action Button
// ─────────────────────────────────────────────────────────────────────────────

class _WaActionBtn extends StatelessWidget {
  const _WaActionBtn({
    required this.icon,
    required this.color,
    required this.label,
    required this.onTap,
  });
  final IconData icon;
  final Color color;
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        width: 70,
        height: 52,
        decoration: BoxDecoration(
          color: color.withOpacity(0.12),
          borderRadius: BorderRadius.circular(26),
          border: Border.all(color: color.withOpacity(0.3)),
        ),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(icon, color: color, size: 18),
            const SizedBox(height: 2),
            Text(label,
                style: TextStyle(
                    color: color, fontSize: 10, fontWeight: FontWeight.w700)),
          ],
        ),
      ),
    );
  }
}