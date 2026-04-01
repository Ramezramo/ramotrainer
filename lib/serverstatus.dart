// ─────────────────────────────────────────────────────────────────────────────
// Server Status Banner
// ─────────────────────────────────────────────────────────────────────────────

import 'package:flutter/material.dart';
import 'package:ramotrainer/consts.dart';
import 'package:ramotrainer/main.dart';
import 'package:ramotrainer/main_file_api_service.dart';
import 'package:ramotrainer/mainpagewidgetssection2.dart';

class ServerStatusBanner extends StatefulWidget {
  const ServerStatusBanner({
    required this.serverOnline,
    required this.onTap,
    required this.onEditUrl,
    required this.onOpenAiSettings,
  });

  final bool? serverOnline;
  final VoidCallback onTap;
  final VoidCallback onEditUrl;
  final VoidCallback onOpenAiSettings;

  @override
  State<ServerStatusBanner> createState() => _ServerStatusBannerState();
}

class _ServerStatusBannerState extends State<ServerStatusBanner> {
  AiHostMode _hostMode = AiHostMode.customServer;

  /// Full raw list from prefs (may contain section labels)
  List<String> _allTokens = [];

  /// Raw index stored in prefs (indexes into _allTokens)
  int _activeRawIndex = 0;

  // ── Helpers ────────────────────────────────────────────────────────────────

  bool _isKey(String t) => t.trimLeft().startsWith('AIza');

  /// Only entries that are real API keys
  List<String> get _keys =>
      _allTokens.where(_isKey).toList();

  /// Raw indices (into _allTokens) that are real keys
  List<int> get _keyRawIndices => [
        for (int i = 0; i < _allTokens.length; i++)
          if (_isKey(_allTokens[i])) i,
      ];

  /// Position of the active raw index among keys only (0-based), or 0 if not found
  int get _activeKeyPosition {
    final pos = _keyRawIndices.indexOf(_activeRawIndex);
    return pos < 0 ? 0 : pos;
  }

  // ── Load / select ──────────────────────────────────────────────────────────

  @override
  void initState() {
    super.initState();
    _loadState();
  }

  Future<void> _loadState() async {
    final mode = await GeminiTokenManager.loadHostMode();
    final tokens = await GeminiTokenManager.loadTokens();
    final idx = await GeminiTokenManager.loadIndex();
    if (!mounted) return;
    setState(() {
      _hostMode = mode;
      _allTokens = tokens;
      _activeRawIndex =
          idx.clamp(0, tokens.isEmpty ? 0 : tokens.length - 1);
    });
  }

  /// Called from the token strip — [keyPosition] is 0-based index among keys only
  Future<void> _selectTokenByKeyPosition(int keyPosition) async {
    final rawIndices = _keyRawIndices;
    if (keyPosition < 0 || keyPosition >= rawIndices.length) return;
    final rawIdx = rawIndices[keyPosition];
    await GeminiTokenManager.setIndex(rawIdx);
    await _loadState();
  }

  @override
  void didUpdateWidget(ServerStatusBanner old) {
    super.didUpdateWidget(old);
    _loadState();
  }

  // ── Status helpers ─────────────────────────────────────────────────────────

  Color get _dotColor => widget.serverOnline == null
      ? AppTokens.textMuted
      : widget.serverOnline!
          ? AppTokens.teal
          : AppTokens.danger;

  String get _statusLabel => widget.serverOnline == null
      ? 'Checking…'
      : widget.serverOnline!
          ? 'AI Online'
          : 'AI Offline';

  bool get _isGemini => _hostMode == AiHostMode.gemini;

  // ── Build ──────────────────────────────────────────────────────────────────

  @override
  Widget build(BuildContext context) {
    final keyCount = _keys.length;
    final activeKeyPos = _activeKeyPosition;

    return Column(
      children: [
        // ── Main banner row ──────────────────────────────────────────────
        GestureDetector(
          onTap: widget.onTap,
          child: Container(
            padding:
                const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
            decoration: BoxDecoration(
              color: AppTokens.bgCard,
              borderRadius: BorderRadius.circular(AppTokens.radiusMd),
              border: Border.all(color: AppTokens.border),
            ),
            child: Row(
              children: [
                // Status dot / spinner
                if (widget.serverOnline == null)
                  const SizedBox(
                    width: 10,
                    height: 10,
                    child: CircularProgressIndicator(
                      strokeWidth: 1.5,
                      color: AppTokens.textMuted,
                    ),
                  )
                else
                  Container(
                    width: 8,
                    height: 8,
                    decoration: BoxDecoration(
                      color: _dotColor,
                      shape: BoxShape.circle,
                      boxShadow: [
                        BoxShadow(
                            color: _dotColor.withOpacity(0.5),
                            blurRadius: 6),
                      ],
                    ),
                  ),
                const SizedBox(width: 10),

                // Status label
                Text(
                  _statusLabel,
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    color: _dotColor,
                    letterSpacing: 0.3,
                  ),
                ),
                const SizedBox(width: 6),

                // Host info
                Expanded(
                  child: _isGemini
                      ? _GeminiHostLabel(
                          keyCount: keyCount,
                          activeKeyPosition: activeKeyPos,
                        )
                      : Text(
                          '· ${AppConfig.baseUrl}',
                          style: const TextStyle(
                              fontSize: 11, color: AppTokens.textMuted),
                          overflow: TextOverflow.ellipsis,
                        ),
                ),

                // Edit URL (custom server only)
                if (!_isGemini)
                  maunIconBtn(
                    icon: Icons.edit_rounded,
                    color: AppTokens.textSecondary,
                    size: 16,
                    onTap: widget.onEditUrl,
                    tooltip: 'Edit URL',
                  ),

                // AI settings button
                maunIconBtn(
                  icon: Icons.tune_rounded,
                  color: _isGemini
                      ? AppTokens.teal
                      : AppTokens.textSecondary,
                  size: 16,
                  onTap: widget.onOpenAiSettings,
                  tooltip: 'AI Host Settings',
                ),
              ],
            ),
          ),
        ),

        // ── Token strip ──────────────────────────────────────────────────
        if (_isGemini && keyCount > 1)
          _TokenStrip(
            keyCount: keyCount,
            activeKeyPosition: activeKeyPos,
            onSelectKey: _selectTokenByKeyPosition,
          ),
      ],
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Gemini host label
// ─────────────────────────────────────────────────────────────────────────────

class _GeminiHostLabel extends StatelessWidget {
  const _GeminiHostLabel({
    required this.keyCount,
    required this.activeKeyPosition,
  });

  /// Number of real API keys (labels excluded)
  final int keyCount;

  /// 0-based position of the active key among real keys only
  final int activeKeyPosition;

  @override
  Widget build(BuildContext context) {
    final hasKeys = keyCount > 0;
    return Row(
      children: [
        Container(
          padding:
              const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
          decoration: BoxDecoration(
            color: AppTokens.teal.withOpacity(0.12),
            borderRadius: BorderRadius.circular(5),
          ),
          child: const Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.auto_awesome_rounded,
                  size: 10, color: AppTokens.teal),
              SizedBox(width: 4),
              Text(
                'Gemini',
                style: TextStyle(
                    fontSize: 10,
                    fontWeight: FontWeight.w700,
                    color: AppTokens.teal,
                    letterSpacing: 0.3),
              ),
            ],
          ),
        ),
        const SizedBox(width: 6),
        Text(
          hasKeys
              ? 'Key ${activeKeyPosition + 1} of $keyCount'
              : 'No keys — tap ⚙',
          style: TextStyle(
              fontSize: 11,
              color:
                  hasKeys ? AppTokens.textMuted : AppTokens.danger),
          overflow: TextOverflow.ellipsis,
        ),
      ],
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Token strip — dots for real keys only
// ─────────────────────────────────────────────────────────────────────────────

class _TokenStrip extends StatelessWidget {
  const _TokenStrip({
    super.key,
    required this.keyCount,
    required this.activeKeyPosition,
    required this.onSelectKey,
  });

  final int keyCount;
  final int activeKeyPosition;
  final void Function(int keyPosition) onSelectKey;

  @override
  Widget build(BuildContext context) {
    // Max dots to show to prevent overflow
    const int maxDots = 11;
    
    // Calculate which "page" of dots to show so the active key is always visible
    final int startOffset = (activeKeyPosition ~/ maxDots) * maxDots;
    final int visibleCount = (keyCount - startOffset).clamp(0, maxDots);

    return Container(
      margin: const EdgeInsets.only(top: 4),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(
        color: AppTokens.teal.withOpacity(0.06),
        borderRadius: BorderRadius.circular(AppTokens.radiusSm),
        border: Border.all(color: AppTokens.teal.withOpacity(0.18)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          const Icon(
            Icons.swap_horiz_rounded,
            size: 14,
            color: AppTokens.teal,
          ),
          const SizedBox(width: 8),
          const Text(
            'Token rotation:',
            style: TextStyle(
              fontSize: 10,
              fontWeight: FontWeight.w600,
              color: AppTokens.teal,
              letterSpacing: 0.2,
            ),
          ),
          const SizedBox(width: 12),
          Flexible(
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: List.generate(visibleCount, (index) {
                final int actualIndex = startOffset + index;
                final bool isActive = actualIndex == activeKeyPosition;
                final bool isUsed = actualIndex < activeKeyPosition;

                return GestureDetector(
                  onTap: () => onSelectKey(actualIndex),
                  child: Padding(
                    padding: const EdgeInsets.only(right: 5),
                    child: AnimatedContainer(
                      duration: const Duration(milliseconds: 250),
                      curve: Curves.easeOutCubic,
                      width: isActive ? 18 : 7,
                      height: 7,
                      decoration: BoxDecoration(
                        color: isActive
                            ? AppTokens.teal
                            : isUsed
                                ? AppTokens.textMuted.withOpacity(0.2)
                                : AppTokens.teal.withOpacity(0.25),
                        borderRadius: BorderRadius.circular(4),
                      ),
                    ),
                  ),
                );
              }),
            ),
          ),
          if (keyCount > (startOffset + visibleCount))
            Padding(
              padding: const EdgeInsets.only(left: 2),
              child: Text(
                '+${keyCount - (startOffset + visibleCount)}more',
                style: TextStyle(
                  fontSize: 9,
                  fontWeight: FontWeight.w500,
                  color: AppTokens.textMuted.withOpacity(0.7),
                ),
              ),
            ),
        ],
      ),
    );
  }
}