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
  int _tokenCount = 0;
  int _activeTokenIndex = 0;

  @override
  void initState() {
    super.initState();
    _loadState();
  }
Future<void> _selectToken(int index) async {
    await GeminiTokenManager.setIndex(index);
    await _loadState();
  }
  Future<void> _loadState() async {
    final mode = await GeminiTokenManager.loadHostMode();
    final tokens = await GeminiTokenManager.loadTokens();
    final idx = await GeminiTokenManager.loadIndex();
    if (!mounted) return;
    setState(() {
      _hostMode = mode;
      _tokenCount = tokens.length;
      _activeTokenIndex = idx.clamp(0, tokens.isEmpty ? 0 : tokens.length - 1);
    });
  }

  @override
  void didUpdateWidget(ServerStatusBanner old) {
    super.didUpdateWidget(old);
    // Refresh token state whenever the banner rebuilds (e.g. after returning from settings)
    _loadState();
  }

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

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        // ── Main banner row ────────────────────────────────────────────────
        GestureDetector(
          onTap: widget.onTap,
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
            decoration: BoxDecoration(
              color: AppTokens.bgCard,
              borderRadius: BorderRadius.only(
                topLeft: Radius.circular(AppTokens.radiusMd),
                topRight: Radius.circular(AppTokens.radiusMd),
                bottomLeft: Radius.circular(AppTokens.radiusMd),
                bottomRight: Radius.circular(AppTokens.radiusMd),
              ),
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
                          blurRadius: 6,
                        ),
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
                          tokenCount: _tokenCount,
                          activeIndex: _activeTokenIndex,
                        )
                      : Text(
                          '· ${AppConfig.baseUrl}',
                          style: const TextStyle(
                            fontSize: 11,
                            color: AppTokens.textMuted,
                          ),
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
                  color: _isGemini ? AppTokens.teal : AppTokens.textSecondary,
                  size: 16,
                  onTap: widget.onOpenAiSettings,
                  tooltip: 'AI Host Settings',
                ),
              ],
            ),
          ),
        ),

        // ── Gemini token rotation strip ────────────────────────────────────
        if (_isGemini && _tokenCount > 1)
          _TokenStrip(
            tokenCount: _tokenCount,
            activeIndex: _activeTokenIndex,
            onSelectToken: _selectToken,
          ),
      ],
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Gemini host label (replaces the URL text when in Gemini mode)
// ─────────────────────────────────────────────────────────────────────────────

class _GeminiHostLabel extends StatelessWidget {
  const _GeminiHostLabel({
    required this.tokenCount,
    required this.activeIndex,
  });

  final int tokenCount;
  final int activeIndex;

  @override
  Widget build(BuildContext context) {
    final hasTokens = tokenCount > 0;
    return Row(
      children: [
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
          decoration: BoxDecoration(
            color: AppTokens.teal.withOpacity(0.12),
            borderRadius: BorderRadius.circular(5),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(
                Icons.auto_awesome_rounded,
                size: 10,
                color: AppTokens.teal,
              ),
              const SizedBox(width: 4),
              Text(
                'Gemini',
                style: const TextStyle(
                  fontSize: 10,
                  fontWeight: FontWeight.w700,
                  color: AppTokens.teal,
                  letterSpacing: 0.3,
                ),
              ),
            ],
          ),
        ),
        const SizedBox(width: 6),
        Text(
          hasTokens
              ? 'Key ${activeIndex + 1} of $tokenCount'
              : 'No keys — tap ⚙',
          style: TextStyle(
            fontSize: 11,
            color: hasTokens ? AppTokens.textMuted : AppTokens.danger,
          ),
          overflow: TextOverflow.ellipsis,
        ),
      ],
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Token strip — small dots showing which key is active
// ─────────────────────────────────────────────────────────────────────────────
class _TokenStrip extends StatelessWidget {
  const _TokenStrip({
    required this.tokenCount,
    required this.activeIndex,
    required this.onSelectToken,
  });

  final int tokenCount;
  final int activeIndex;
  final void Function(int) onSelectToken;

  @override
  Widget build(BuildContext context) {
    final visible = tokenCount.clamp(1, 12);

    return Container(
      margin: const EdgeInsets.only(top: 4),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 7),
      decoration: BoxDecoration(
        color: AppTokens.teal.withOpacity(0.06),
        borderRadius: BorderRadius.circular(AppTokens.radiusSm),
        border: Border.all(color: AppTokens.teal.withOpacity(0.18)),
      ),
      child: Row(
        children: [
          const Icon(Icons.swap_horiz_rounded, size: 12, color: AppTokens.teal),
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
          const SizedBox(width: 10),
          Expanded(
            child: Row(
              children: List.generate(visible, (i) {
                final isActive = i == activeIndex;
                final isUsed = i < activeIndex;
                return Padding(
                  padding: const EdgeInsets.only(right: 4),
                  child: GestureDetector(
                    onTap: () => onSelectToken(i),
                    child: Tooltip(
                      message: 'Switch to key ${i + 1}',
                      child: AnimatedContainer(
                        duration: const Duration(milliseconds: 250),
                        width: isActive ? 18 : 8,
                        height: 8,
                        decoration: BoxDecoration(
                          color: isActive
                              ? AppTokens.teal
                              : isUsed
                                  ? AppTokens.textMuted.withOpacity(0.3)
                                  : AppTokens.teal.withOpacity(0.25),
                          borderRadius: BorderRadius.circular(4),
                          border: Border.all(
                            color: isActive
                                ? AppTokens.teal
                                : Colors.transparent,
                            width: 1,
                          ),
                        ),
                      ),
                    ),
                  ),
                );
              }),
            ),
          ),
          if (tokenCount > 12)
            Text(
              '+${tokenCount - 12} more',
              style: const TextStyle(fontSize: 10, color: AppTokens.textMuted),
            ),
        ],
      ),
    );
  }
}