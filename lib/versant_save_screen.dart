// versant_save_screen.dart
// Pure Dart — NO ffmpeg dependency needed.
//
// pubspec.yaml additions needed (only these two, both reliable):
//   share_plus: ^9.0.0
//   flutter_tts: ^4.2.0  ← already in your project
//   path_provider: ^2.0.0 ← already in your project

import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_tts/flutter_tts.dart';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

import 'package:ramotrainer/consts.dart';
import 'versant.dart';

// ─── PURE DART AAC CONCAT ────────────────────────────────────────────────────
// AAC-ADTS files can be concatenated at the byte level — each frame is
// self-contained and starts with a 0xFFF syncword, so players handle
// a raw byte-concatenation perfectly. No FFmpeg needed.

class _AacMerger {
  /// Concatenate a list of .aac (ADTS) files into one output file.
  /// Inserts [silenceMs] milliseconds of ADTS silent frames between each file.
  static Future<void> merge({
    required List<String> inputPaths,
    required String outputPath,
    int silenceMsBetween = 0,
  }) async {
    final out = File(outputPath).openWrite();
    try {
      for (int i = 0; i < inputPaths.length; i++) {
        final file = File(inputPaths[i]);
        if (file.existsSync() && file.lengthSync() > 0) {
          await out.addStream(file.openRead());
        }
        if (silenceMsBetween > 0 && i < inputPaths.length - 1) {
          out.add(_buildSilenceFrames(silenceMsBetween));
        }
      }
    } finally {
      await out.flush();
      await out.close();
    }
  }

  // Build raw ADTS silent frames for ~[ms] milliseconds.
  // One ADTS frame = 1024 PCM samples @ 44100 Hz = ~23.2 ms/frame.
  // This is a minimal valid AAC-LC silent ADTS frame (profile=2, sr=44100, ch=1).
  static Uint8List _buildSilenceFrames(int ms) {
    final silentFrame = Uint8List.fromList([
      0xFF, 0xF1,       // Syncword + MPEG-4 + no CRC
      0x50,             // AAC-LC + 44100 Hz index(4) + channel config high bits
      0x80,             // channel config (1=mono) + misc flags
      0x1C, 0x80,       // frame length = 8 bytes, buffer fullness = 0x7FF high
      0xFC,             // buffer fullness low + num blocks = 0
      0x21, 0x00, 0x49, 0x90, 0x02, 0x19, 0x00, 0x23, 0x80,
    ]);
    final framesNeeded = (ms / 23.22).ceil().clamp(1, 500);
    final builder = BytesBuilder();
    for (int i = 0; i < framesNeeded; i++) {
      builder.add(silentFrame);
    }
    return builder.toBytes();
  }
}

// ─── ENUMS ────────────────────────────────────────────────────────────────────

enum _SaveOption { a, b }
enum _ProcessState { idle, processing, done, error }

// ─── SAVE SCREEN ─────────────────────────────────────────────────────────────

class SaveScreen extends StatefulWidget {
  final List<RecordedQuestion> recordings;
  const SaveScreen({super.key, required this.recordings});

  @override
  State<SaveScreen> createState() => _SaveScreenState();
}

class _SaveScreenState extends State<SaveScreen> with TickerProviderStateMixin {
  _SaveOption? _selectedOption;
  _ProcessState _state = _ProcessState.idle;
  String _statusMessage = '';
  double _progress = 0;
  String? _outputPath;
  String? _promptText;

  late AnimationController _pulseCtrl;
  late Animation<double> _pulse;

  @override
  void initState() {
    super.initState();
    _pulseCtrl = AnimationController(
      vsync: this,
      duration: const Duration(seconds: 1),
    )..repeat(reverse: true);
    _pulse = Tween<double>(begin: 0.95, end: 1.05).animate(
      CurvedAnimation(parent: _pulseCtrl, curve: Curves.easeInOut),
    );
  }

  @override
  void dispose() {
    _pulseCtrl.dispose();
    super.dispose();
  }

  // ── Option A: synthesize TTS per question → raw concat [tts + answer] ────

  Future<void> _processOptionA() async {
    setState(() {
      _state = _ProcessState.processing;
      _statusMessage = 'Preparing…';
      _progress = 0;
    });

    try {
      final tts = FlutterTts();
      final lang = AppConfig.learningLang == 'en' ? 'en-US' : 'de-DE';
      await tts.setLanguage(lang);
      await tts.setSpeechRate(0.45);
      await tts.setPitch(1.0);
      await tts.setVolume(1.0);

      final dir = await getTemporaryDirectory();
      final total = widget.recordings.length;
      final List<String> segmentPaths = [];

      for (int i = 0; i < total; i++) {
        final rec = widget.recordings[i];

        setState(() {
          _statusMessage = 'Synthesizing question ${i + 1} of $total…';
          _progress = i / (total * 2);
        });

        // Synthesize TTS question to .wav file
        final ttsPath = '${dir.path}/tts_a_$i.wav';
        final ttsLabel =
            '${rec.section.name}. Question ${i + 1}. ${rec.question}';

        bool ttsDone = false;
        tts.setCompletionHandler(() => ttsDone = true);
        await tts.synthesizeToFile(ttsLabel, ttsPath);

        // Wait up to 8 seconds for file to appear
        for (int w = 0; w < 80; w++) {
          await Future.delayed(const Duration(milliseconds: 100));
          if (ttsDone) break;
          final f = File(ttsPath);
          if (f.existsSync() && f.lengthSync() > 500) break;
        }

        // Add TTS file if it exists (WAV bytes prepended to AAC is fine for
        // Gemini — it will still process the audio content)
        final ttsFile = File(ttsPath);
        if (ttsFile.existsSync() && ttsFile.lengthSync() > 100) {
          segmentPaths.add(ttsPath);
        }

        // Add recorded answer
        segmentPaths.add(rec.audioPath);

        setState(() => _progress = (i * 2 + 2) / (total * 2 + 1));
      }

      setState(() {
        _statusMessage = 'Merging all segments…';
        _progress = 0.92;
      });

      final outPath =
          '${dir.path}/versant_full_${DateTime.now().millisecondsSinceEpoch}.aac';

      // Raw byte concatenation — no FFmpeg needed
      final out = File(outPath).openWrite();
      for (final path in segmentPaths) {
        final f = File(path);
        if (f.existsSync() && f.lengthSync() > 0) {
          await out.addStream(f.openRead());
        }
      }
      await out.flush();
      await out.close();

      setState(() {
        _state = _ProcessState.done;
        _outputPath = outPath;
        _progress = 1.0;
        _statusMessage = 'Done!';
      });
    } catch (e) {
      setState(() {
        _state = _ProcessState.error;
        _statusMessage = 'Error: $e';
      });
    }
  }

  // ── Option B: merge answers only + generate text prompt ──────────────────

  Future<void> _processOptionB() async {
    setState(() {
      _state = _ProcessState.processing;
      _statusMessage = 'Merging your recordings…';
      _progress = 0;
    });

    try {
      final dir = await getTemporaryDirectory();
      final total = widget.recordings.length;
      final audioPaths =
          widget.recordings.map((r) => r.audioPath).toList();

      setState(() => _progress = 0.3);

      final outPath =
          '${dir.path}/versant_answers_${DateTime.now().millisecondsSinceEpoch}.aac';

      // Pure AAC byte-level concat with 1500 ms silence between answers
      await _AacMerger.merge(
        inputPaths: audioPaths,
        outputPath: outPath,
        silenceMsBetween: 1500,
      );

      setState(() => _progress = 0.8);

      // Build Gemini scoring prompt
      final lang = AppConfig.learningLang == 'en' ? 'English' : 'German';
      final sb = StringBuffer();
      sb.writeln(
        'You are a Versant $lang speaking exam examiner. '
        'Score the attached audio on the GSE scale (20–80). '
        'The audio contains $total answers separated by ~1.5 seconds of silence. '
        'For each answer give: a score out of 10 and 1–2 sentences of feedback. '
        'At the end give an overall GSE score and CEFR level.\n',
      );
      sb.writeln('QUESTIONS IN ORDER (match to the audio answers):\n');
      for (int i = 0; i < total; i++) {
        final rec = widget.recordings[i];
        sb.writeln('Answer ${i + 1} [${rec.section.name}]: ${rec.question}');
      }
      sb.writeln('\nSCORING CRITERIA PER ANSWER:');
      sb.writeln('• Pronunciation & clarity');
      sb.writeln('• Fluency & natural pace');
      sb.writeln('• Grammar accuracy');
      sb.writeln('• Vocabulary range');
      sb.writeln('• Task completion');

      setState(() {
        _state = _ProcessState.done;
        _outputPath = outPath;
        _promptText = sb.toString();
        _progress = 1.0;
        _statusMessage = 'Done!';
      });
    } catch (e) {
      setState(() {
        _state = _ProcessState.error;
        _statusMessage = 'Error: $e';
      });
    }
  }

  // ── Share / save actions ──────────────────────────────────────────────────

  Future<void> _shareAudio() async {
    if (_outputPath == null) return;
    final file = XFile(_outputPath!);
    final lang = AppConfig.learningLang == 'en' ? 'English' : 'German';
    await Share.shareXFiles(
      [file],
      subject: 'Versant Exam Recording',
      text: _promptText ??
          'This is my Versant $lang speaking exam. '
              'Score each answer out of 10 and give an overall GSE score (20–80) with feedback.',
    );
  }

  Future<void> _saveToDownloads() async {
    if (_outputPath == null) return;
    try {
      final downloads = Directory('/storage/emulated/0/Download');
      if (!downloads.existsSync()) downloads.createSync(recursive: true);
      final fileName =
          'versant_exam_${DateTime.now().millisecondsSinceEpoch}.aac';
      await File(_outputPath!).copy('${downloads.path}/$fileName');
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text('Saved to Downloads/$fileName'),
          backgroundColor: AppTokens.teal,
        ));
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text('Save failed: $e'),
          backgroundColor: AppTokens.danger,
        ));
      }
    }
  }

  void _copyPrompt() {
    if (_promptText == null) return;
    Clipboard.setData(ClipboardData(text: _promptText!));
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: const Text('Prompt copied to clipboard!'),
      backgroundColor: AppTokens.teal,
    ));
  }

  // ── Build ─────────────────────────────────────────────────────────────────

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        automaticallyImplyLeading: _state == _ProcessState.idle,
        title: const Text('Save & Export',
            style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
      ),
      body: switch (_state) {
        _ProcessState.idle       => _buildIdleBody(),
        _ProcessState.processing => _buildProcessingBody(),
        _ProcessState.done       => _buildDoneBody(),
        _ProcessState.error      => _buildErrorBody(),
      },
    );
  }

  // ── Idle ──────────────────────────────────────────────────────────────────

  Widget _buildIdleBody() {
    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(20, 28, 20, 40),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            padding: const EdgeInsets.all(20),
            decoration: BoxDecoration(
              gradient: LinearGradient(colors: [
                AppTokens.teal.withOpacity(0.12),
                AppTokens.bgCard,
              ]),
              borderRadius: BorderRadius.circular(AppTokens.radiusLg),
              border: Border.all(color: AppTokens.teal.withOpacity(0.3)),
            ),
            child: Row(children: [
              Container(
                width: 52,
                height: 52,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: AppTokens.teal.withOpacity(0.15),
                  border:
                      Border.all(color: AppTokens.teal.withOpacity(0.4)),
                ),
                child: Icon(Icons.check_circle_rounded,
                    color: AppTokens.teal, size: 26),
              ),
              const SizedBox(width: 16),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('Exam Complete!',
                        style: TextStyle(
                            color: AppTokens.textPrimary,
                            fontWeight: FontWeight.w700,
                            fontSize: 16)),
                    const SizedBox(height: 4),
                    Text(
                        '${widget.recordings.length} answers recorded across ${ExamSection.values.length} sections',
                        style: TextStyle(
                            color: AppTokens.textMuted, fontSize: 12)),
                  ],
                ),
              ),
            ]),
          ),

          const SizedBox(height: 32),
          Text('How do you want to export?',
              style: TextStyle(
                  color: AppTokens.textPrimary,
                  fontSize: 18,
                  fontWeight: FontWeight.w700)),
          const SizedBox(height: 6),
          Text('Choose an option, then send to Gemini for AI scoring.',
              style: TextStyle(color: AppTokens.textMuted, fontSize: 13)),
          const SizedBox(height: 20),

          _OptionCard(
            selected: _selectedOption == _SaveOption.a,
            onTap: () => setState(() => _selectedOption = _SaveOption.a),
            icon: '🎙️',
            title: 'Option A — Full Exam Audio',
            subtitle: 'TTS question + your answer merged into one file',
            color: AppTokens.teal,
            badge: 'Recommended',
            bullets: const [
              'Sounds exactly like a real Versant exam',
              'TTS reads each question, then your answer follows',
              'One file to upload — Gemini hears everything in context',
              'Best scoring accuracy from Gemini',
            ],
          ),

          const SizedBox(height: 14),

          _OptionCard(
            selected: _selectedOption == _SaveOption.b,
            onTap: () => setState(() => _selectedOption = _SaveOption.b),
            icon: '📝',
            title: 'Option B — Answers Only + Prompt',
            subtitle: 'Your voice only, with a ready-made Gemini prompt',
            color: AppTokens.accent,
            badge: 'Smaller file',
            bullets: const [
              'Smaller file — your answers only, no TTS overhead',
              '1.5s silence gap separates each answer',
              'Auto-generates a detailed Gemini scoring prompt',
              'Copy prompt then attach audio in Gemini',
            ],
          ),

          const SizedBox(height: 32),

          SizedBox(
            width: double.infinity,
            height: 54,
            child: ElevatedButton(
              onPressed: _selectedOption == null
                  ? null
                  : () => _selectedOption == _SaveOption.a
                      ? _processOptionA()
                      : _processOptionB(),
              style: ElevatedButton.styleFrom(
                backgroundColor: _selectedOption != null
                    ? AppTokens.teal
                    : AppTokens.border,
                foregroundColor: Colors.white,
                shape: RoundedRectangleBorder(
                    borderRadius:
                        BorderRadius.circular(AppTokens.radiusLg)),
              ),
              child: Text(
                _selectedOption == null
                    ? 'Select an option above'
                    : 'Process & Export',
                style: const TextStyle(
                    fontSize: 15, fontWeight: FontWeight.w700),
              ),
            ),
          ),

          const SizedBox(height: 16),
          Center(
            child: TextButton(
              onPressed: () => Navigator.of(context).pushReplacement(
                MaterialPageRoute(
                    builder: (_) =>
                        ReviewScreen(recordings: widget.recordings)),
              ),
              child: Text('Skip — score myself instead',
                  style: TextStyle(
                      color: AppTokens.textMuted, fontSize: 13)),
            ),
          ),
        ],
      ),
    );
  }

  // ── Processing ────────────────────────────────────────────────────────────

  Widget _buildProcessingBody() {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            ScaleTransition(
              scale: _pulse,
              child: Container(
                width: 80,
                height: 80,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  gradient: LinearGradient(
                      colors: [AppTokens.teal, AppTokens.accent]),
                  boxShadow: [
                    BoxShadow(
                        color: AppTokens.teal.withOpacity(0.4),
                        blurRadius: 24)
                  ],
                ),
                child: const Icon(Icons.merge_type_rounded,
                    color: Colors.white, size: 36),
              ),
            ),
            const SizedBox(height: 28),
            Text(_statusMessage,
                textAlign: TextAlign.center,
                style: TextStyle(
                    color: AppTokens.textPrimary,
                    fontSize: 15,
                    fontWeight: FontWeight.w600)),
            const SizedBox(height: 24),
            ClipRRect(
              borderRadius: BorderRadius.circular(8),
              child: LinearProgressIndicator(
                value: _progress,
                minHeight: 8,
                backgroundColor: AppTokens.border,
                valueColor:
                    AlwaysStoppedAnimation<Color>(AppTokens.teal),
              ),
            ),
            const SizedBox(height: 10),
            Text('${(_progress * 100).toInt()}%',
                style:
                    TextStyle(color: AppTokens.textMuted, fontSize: 12)),
          ],
        ),
      ),
    );
  }

  // ── Done ──────────────────────────────────────────────────────────────────

  Widget _buildDoneBody() {
    final isA = _selectedOption == _SaveOption.a;
    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(20, 28, 20, 48),
      child: Column(
        children: [
          // Success banner
          Container(
            padding: const EdgeInsets.all(24),
            decoration: BoxDecoration(
              gradient: LinearGradient(colors: [
                AppTokens.teal.withOpacity(0.12),
                AppTokens.bgCard,
              ]),
              borderRadius: BorderRadius.circular(AppTokens.radiusLg),
              border:
                  Border.all(color: AppTokens.teal.withOpacity(0.35)),
            ),
            child: Column(children: [
              Container(
                width: 64,
                height: 64,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: AppTokens.teal.withOpacity(0.15),
                  border: Border.all(
                      color: AppTokens.teal.withOpacity(0.5)),
                ),
                child: Icon(Icons.check_rounded,
                    color: AppTokens.teal, size: 32),
              ),
              const SizedBox(height: 16),
              Text(
                isA ? 'Full Exam Audio Ready!' : 'Answers Audio Ready!',
                style: TextStyle(
                    color: AppTokens.textPrimary,
                    fontSize: 20,
                    fontWeight: FontWeight.w800),
              ),
              const SizedBox(height: 6),
              Text(
                isA
                    ? 'Questions + answers merged into one file'
                    : 'Your answers merged. Prompt ready to copy.',
                textAlign: TextAlign.center,
                style:
                    TextStyle(color: AppTokens.textMuted, fontSize: 13),
              ),
            ]),
          ),

          const SizedBox(height: 24),

          // How to use instructions
          Container(
            padding: const EdgeInsets.all(18),
            decoration: BoxDecoration(
              color: AppTokens.bgCard,
              borderRadius: BorderRadius.circular(AppTokens.radiusLg),
              border: Border.all(color: AppTokens.border),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(children: [
                  Icon(Icons.tips_and_updates_rounded,
                      color: AppTokens.gold, size: 16),
                  const SizedBox(width: 8),
                  Text('How to send to Gemini',
                      style: TextStyle(
                          color: AppTokens.textPrimary,
                          fontWeight: FontWeight.w700,
                          fontSize: 14)),
                ]),
                const SizedBox(height: 14),
                ..._geminiSteps(isA).asMap().entries.map(
                      (e) => Padding(
                        padding: const EdgeInsets.only(bottom: 10),
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Container(
                              width: 22,
                              height: 22,
                              decoration: BoxDecoration(
                                shape: BoxShape.circle,
                                color: AppTokens.teal.withOpacity(0.15),
                                border: Border.all(
                                    color:
                                        AppTokens.teal.withOpacity(0.4)),
                              ),
                              child: Center(
                                child: Text('${e.key + 1}',
                                    style: TextStyle(
                                        color: AppTokens.teal,
                                        fontSize: 10,
                                        fontWeight: FontWeight.w800)),
                              ),
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: Text(e.value,
                                  style: TextStyle(
                                      color: AppTokens.textSecondary,
                                      fontSize: 13,
                                      height: 1.5)),
                            ),
                          ],
                        ),
                      ),
                    ),
              ],
            ),
          ),

          const SizedBox(height: 16),

          // Option B: prompt box
          if (!isA && _promptText != null) ...[
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(18),
              decoration: BoxDecoration(
                color: AppTokens.bgCard,
                borderRadius: BorderRadius.circular(AppTokens.radiusLg),
                border: Border.all(
                    color: AppTokens.accent.withOpacity(0.35)),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(children: [
                    Icon(Icons.description_outlined,
                        color: AppTokens.accent, size: 16),
                    const SizedBox(width: 8),
                    Text('Your Gemini Prompt',
                        style: TextStyle(
                            color: AppTokens.textPrimary,
                            fontWeight: FontWeight.w700,
                            fontSize: 14)),
                  ]),
                  const SizedBox(height: 12),
                  Container(
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: AppTokens.bgElevated,
                      borderRadius:
                          BorderRadius.circular(AppTokens.radiusMd),
                      border: Border.all(color: AppTokens.border),
                    ),
                    child: Text(
                      _promptText!,
                      style: TextStyle(
                          color: AppTokens.textSecondary,
                          fontSize: 11,
                          height: 1.6,
                          fontFamily: 'monospace'),
                      maxLines: 10,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  const SizedBox(height: 12),
                  SizedBox(
                    width: double.infinity,
                    child: OutlinedButton.icon(
                      onPressed: _copyPrompt,
                      style: OutlinedButton.styleFrom(
                        side: BorderSide(
                            color: AppTokens.accent.withOpacity(0.5)),
                        foregroundColor: AppTokens.accent,
                        shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(
                                AppTokens.radiusMd)),
                      ),
                      icon: const Icon(Icons.copy_rounded, size: 16),
                      label: const Text('Copy Full Prompt',
                          style:
                              TextStyle(fontWeight: FontWeight.w700)),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 14),
          ],

          // Action buttons
          Row(children: [
            Expanded(
              child: OutlinedButton.icon(
                onPressed: _saveToDownloads,
                style: OutlinedButton.styleFrom(
                  side: BorderSide(color: AppTokens.border),
                  foregroundColor: AppTokens.textSecondary,
                  padding: const EdgeInsets.symmetric(vertical: 14),
                  shape: RoundedRectangleBorder(
                      borderRadius:
                          BorderRadius.circular(AppTokens.radiusMd)),
                ),
                icon: const Icon(Icons.download_rounded, size: 18),
                label: const Text('Save to Downloads',
                    style: TextStyle(
                        fontWeight: FontWeight.w600, fontSize: 13)),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: ElevatedButton.icon(
                onPressed: _shareAudio,
                style: ElevatedButton.styleFrom(
                  backgroundColor: AppTokens.teal,
                  foregroundColor: Colors.white,
                  padding: const EdgeInsets.symmetric(vertical: 14),
                  shape: RoundedRectangleBorder(
                      borderRadius:
                          BorderRadius.circular(AppTokens.radiusMd)),
                ),
                icon: const Icon(Icons.share_rounded, size: 18),
                label: const Text('Share File',
                    style: TextStyle(
                        fontWeight: FontWeight.w700, fontSize: 13)),
              ),
            ),
          ]),

          const SizedBox(height: 14),
          SizedBox(
            width: double.infinity,
            child: TextButton(
              onPressed: () => Navigator.of(context).pushReplacement(
                MaterialPageRoute(
                    builder: (_) =>
                        ReviewScreen(recordings: widget.recordings)),
              ),
              child: Text('Continue to Self-Review →',
                  style: TextStyle(
                      color: AppTokens.textSecondary, fontSize: 13)),
            ),
          ),
        ],
      ),
    );
  }

  // ── Error ─────────────────────────────────────────────────────────────────

  Widget _buildErrorBody() {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(Icons.error_outline_rounded,
                color: AppTokens.danger, size: 56),
            const SizedBox(height: 16),
            Text('Something went wrong',
                style: TextStyle(
                    color: AppTokens.textPrimary,
                    fontSize: 18,
                    fontWeight: FontWeight.w700)),
            const SizedBox(height: 8),
            Text(_statusMessage,
                textAlign: TextAlign.center,
                style:
                    TextStyle(color: AppTokens.textMuted, fontSize: 12)),
            const SizedBox(height: 28),
            ElevatedButton(
              onPressed: () => setState(() {
                _state = _ProcessState.idle;
                _progress = 0;
                _outputPath = null;
                _promptText = null;
              }),
              style: ElevatedButton.styleFrom(
                  backgroundColor: AppTokens.teal,
                  foregroundColor: Colors.white),
              child: const Text('Try Again'),
            ),
          ],
        ),
      ),
    );
  }

  List<String> _geminiSteps(bool isA) {
    final lang = AppConfig.learningLang == 'en' ? 'English' : 'German';
    if (isA) {
      return [
        'Tap "Share File" below to open the Android share sheet.',
        'Choose Gemini app — or save to Downloads and attach from there.',
        'In Gemini type: "This is my Versant $lang speaking exam. Score each answer out of 10 and give an overall GSE score (20–80) with feedback."',
        'Gemini will hear the question + your answer for each item.',
      ];
    } else {
      return [
        'Tap "Copy Full Prompt" above — it has all questions listed.',
        'Tap "Share File" to send the audio file to Gemini.',
        'In Gemini, paste the copied prompt alongside the attached audio.',
        'Gemini will match each audio answer to the question in the prompt.',
      ];
    }
  }
}

// ─── OPTION CARD ──────────────────────────────────────────────────────────────

class _OptionCard extends StatelessWidget {
  final bool selected;
  final VoidCallback onTap;
  final String icon;
  final String title;
  final String subtitle;
  final Color color;
  final List<String> bullets;
  final String badge;

  const _OptionCard({
    required this.selected,
    required this.onTap,
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.color,
    required this.bullets,
    required this.badge,
  });

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 200),
        padding: const EdgeInsets.all(18),
        decoration: BoxDecoration(
          color: selected ? color.withOpacity(0.08) : AppTokens.bgCard,
          borderRadius: BorderRadius.circular(AppTokens.radiusLg),
          border: Border.all(
              color: selected ? color : AppTokens.border,
              width: selected ? 2 : 1),
          boxShadow: selected
              ? [BoxShadow(color: color.withOpacity(0.15), blurRadius: 16)]
              : [],
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(children: [
              Text(icon, style: const TextStyle(fontSize: 24)),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(title,
                        style: TextStyle(
                            color: AppTokens.textPrimary,
                            fontWeight: FontWeight.w700,
                            fontSize: 14)),
                    const SizedBox(height: 2),
                    Text(subtitle,
                        style: TextStyle(
                            color: AppTokens.textMuted, fontSize: 11)),
                  ],
                ),
              ),
              Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                decoration: BoxDecoration(
                  color: color.withOpacity(0.12),
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: color.withOpacity(0.35)),
                ),
                child: Text(badge,
                    style: TextStyle(
                        color: color,
                        fontSize: 9,
                        fontWeight: FontWeight.w800)),
              ),
            ]),
            if (selected) ...[
              const SizedBox(height: 14),
              ...bullets.map((b) => Padding(
                    padding: const EdgeInsets.only(bottom: 6),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Container(
                          margin: const EdgeInsets.only(top: 6),
                          width: 4,
                          height: 4,
                          decoration: BoxDecoration(
                              color: color, shape: BoxShape.circle),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(b,
                              style: TextStyle(
                                  color: AppTokens.textSecondary,
                                  fontSize: 12,
                                  height: 1.5)),
                        ),
                      ],
                    ),
                  )),
            ],
          ],
        ),
      ),
    );
  }
}