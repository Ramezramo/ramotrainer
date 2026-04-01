import 'dart:math';

import 'package:flutter/material.dart';
import 'package:ramotrainer/conversation_screen.dart';
import 'package:ramotrainer/dictionary_service.dart';
import 'package:ramotrainer/main.dart';
import 'package:ramotrainer/main_file_api_service.dart';
import 'package:ramotrainer/mainpagewidgetssection2.dart';

// ─────────────────────────────────────────────────────────────────────────────
// Shared widgets
// ─────────────────────────────────────────────────────────────────────────────

class AppButton extends StatelessWidget {
  const AppButton({
    required this.label,
    required this.icon,
    required this.onPressed,
    this.filled = false,
    this.borderColor,
    this.foregroundColor,
    this.flexible = true,
  });

  final String label;
  final IconData icon;
  final VoidCallback? onPressed;
  final bool filled;
  final Color? borderColor;
  final Color? foregroundColor;
  final bool flexible;

  static final _shape = RoundedRectangleBorder(
    borderRadius: BorderRadius.circular(14),
  );

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;

    final child = Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(icon, size: 20),
        const SizedBox(width: 8),
        Text(
          label,
          style: const TextStyle(
            fontSize: 16,
            fontWeight: FontWeight.w600,
          ),
        ),
      ],
    );

    final width = flexible ? double.infinity : null;

    return SizedBox(
      width: width,
      height: 48,
      child: filled
          ? FilledButton(
              onPressed: onPressed,
              style: FilledButton.styleFrom(
                shape: _shape,
                elevation: 1,
                backgroundColor: cs.primary,
                foregroundColor: cs.onPrimary,
              ),
              child: child,
            )
          : OutlinedButton(
              onPressed: onPressed,
              style: OutlinedButton.styleFrom(
                shape: _shape,
                side: BorderSide(
                  color: borderColor ?? cs.primary,
                  width: 1.5,
                ),
                foregroundColor: foregroundColor,
                elevation: 0,
              ),
              child: child,
            ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Result Screen
// ─────────────────────────────────────────────────────────────────────────────

class _ResultScreen extends StatelessWidget {
  const _ResultScreen({
    required this.score,
    required this.total,
    required this.phrase,
    required this.onRestart,
    required this.onHome,
  });

  final int score;
  final int total;
  final String phrase;
  final VoidCallback onRestart;
  final VoidCallback onHome;

  int get _pct => total > 0 ? (score / total * 100).round() : 0;

  String get _emoji {
    if (_pct == 100) return '🏆';
    if (_pct >= 70) return '👏';
    if (_pct >= 40) return '🚀';
    return '💪';
  }

  String get _label {
    if (_pct == 100) return 'Perfect run!';
    if (_pct >= 70) return 'Great job!';
    if (_pct >= 40) return 'Almost there!';
    return 'Keep training!';
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;

    return Scaffold(
      backgroundColor: cs.background,
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              // Emoji + header
              Column(
                children: [
                  Text(
                    _emoji,
                    style: const TextStyle(
                      fontSize: 80,
                      height: 1.0,
                    ),
                  ),
                  const SizedBox(height: 8),
                  Text(
                    'Session Complete!',
                    style: TextStyle(
                      fontSize: 26,
                      fontWeight: FontWeight.bold,
                      color: cs.primary,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    _label,
                    style: TextStyle(
                      fontSize: 16,
                      color: cs.onSurface.withOpacity(0.8),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 24),
              // Score ring
              _ScoreRing(pct: _pct, score: score, total: total),
              const SizedBox(height: 32),
              // Buttons
              AppButton(
                label: 'Train Again',
                icon: Icons.refresh_rounded,
                onPressed: onRestart,
                filled: true,
              ),
              const SizedBox(height: 12),
              AppButton(
                label: 'Take Final Exam',
                icon: Icons.emoji_events_rounded,
                onPressed: () => Navigator.pushReplacement(
                  context,
                  MaterialPageRoute(
                    builder: (_) => FinalExamScreen(phrase: phrase),
                  ),
                ),
                borderColor: cs.primary,
                foregroundColor: cs.primary,
              ),
              const SizedBox(height: 12),
              AppButton(
                label: 'Home',
                icon: Icons.home_rounded,
                onPressed: onHome,
                borderColor: cs.secondary,
                foregroundColor: cs.secondary,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _ScoreRing extends StatelessWidget {
  const _ScoreRing({
    required this.pct,
    required this.score,
    required this.total,
  });

  final int pct;
  final int score;
  final int total;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;

    return Container(
      width: 150,
      height: 150,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        gradient: LinearGradient(
          colors: [
            cs.primary.withOpacity(0.1),
            cs.primary.withOpacity(0.05),
          ],
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ),
        border: Border.all(
          color: cs.primary.withOpacity(0.4),
          width: 2,
        ),
      ),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Text(
            '$pct%',
            style: TextStyle(
              fontSize: 36,
              fontWeight: FontWeight.w800,
              color: cs.primary,
            ),
          ),
          Text(
            '$score / $total',
            style: TextStyle(
              fontSize: 14,
              color: cs.onSurface.withOpacity(0.7),
            ),
          ),
        ],
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Conversation Practice Card
// ─────────────────────────────────────────────────────────────────────────────

class _ConversationPracticeCard extends StatefulWidget {
  const _ConversationPracticeCard({required this.phrase});

  final String phrase;

  @override
  State<_ConversationPracticeCard> createState() =>
      _ConversationPracticeCardState();
}

class _ConversationPracticeCardState
    extends State<_ConversationPracticeCard> {
  bool _loading = false;
  String? _error;

  Future<void> _generateAndStart() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final script =
          await ConversationAiService.generateScriptFromText(widget.phrase);
      if (!mounted) return;
      Navigator.push(
        context,
        MaterialPageRoute(
          builder: (_) => ConversationChatScreen(
            script: script,
            scriptLines: parseScript(script),
          ),
        ),
      );
    } catch (e) {
      if (mounted) setState(() => _error = 'Could not generate: $e');
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;

    return Card(
      elevation: 2,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: BorderSide(color: cs.primary.withOpacity(0.15)),
      ),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // Header row
            Row(
              children: [
                Container(
                  decoration: BoxDecoration(
                    color: cs.primary.withOpacity(0.15),
                    borderRadius: BorderRadius.circular(24),
                  ),
                  padding: const EdgeInsets.all(6),
                  child: Icon(
                    Icons.chat_bubble_outline_rounded,
                    color: cs.primary,
                    size: 18,
                  ),
                ),
                const SizedBox(width: 8),
                Text(
                  'Keep practicing?',
                  style: TextStyle(
                    color: cs.primary,
                    fontWeight: FontWeight.bold,
                    fontSize: 14,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Text(
              'Turn this text into a live conversation — the AI '
              'will generate a dialogue and practice it with you.',
              style: TextStyle(
                color: cs.onSurface.withOpacity(0.75),
                fontSize: 13.5,
                height: 1.5,
              ),
            ),
            if (_error != null) ...[
              const SizedBox(height: 8),
              Text(
                _error!,
                style: TextStyle(
                  color: Colors.red.shade700,
                  fontSize: 12,
                  fontStyle: FontStyle.italic,
                ),
              ),
            ],
            const SizedBox(height: 12),
            AppButton(
              label: _loading
                  ? 'Generating conversation...'
                  : 'Practice as Conversation',
              icon: _loading
                  ? Icons.hourglass_empty_rounded
                  : Icons.auto_awesome_rounded,
              onPressed: _loading ? null : _generateAndStart,
              filled: true,
              borderColor: cs.primary,
              foregroundColor: cs.onPrimary,
              flexible: true,
            ),
          ],
        ),
      ),
    );
  }
}