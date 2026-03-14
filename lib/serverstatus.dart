


// ─────────────────────────────────────────────────────────────────────────────
// Server Status Banner
// ─────────────────────────────────────────────────────────────────────────────

import 'package:flutter/material.dart';
import 'package:ramotrainer/consts.dart';
import 'package:ramotrainer/main.dart';
import 'package:ramotrainer/mainpagewidgetssection2.dart';

class ServerStatusBanner extends StatelessWidget {
  const ServerStatusBanner({
    required this.serverOnline,
    required this.onTap,
    required this.onEditUrl,
  });

  final bool? serverOnline;
  final VoidCallback onTap;
  final VoidCallback onEditUrl;

  Color get _dotColor => serverOnline == null
      ? AppTokens.textMuted
      : serverOnline!
          ? AppTokens.teal
          : AppTokens.danger;

  String get _label => serverOnline == null
      ? 'Checking…'
      : serverOnline!
          ? 'AI Online'
          : 'AI Offline';

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        decoration: BoxDecoration(
          color: AppTokens.bgCard,
          borderRadius: BorderRadius.circular(AppTokens.radiusMd),
          border: Border.all(color: AppTokens.border),
        ),
        child: Row(
          children: [
            // Animated dot
            if (serverOnline == null)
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
                    BoxShadow(color: _dotColor.withOpacity(0.5), blurRadius: 6),
                  ],
                ),
              ),
            const SizedBox(width: 10),
            Text(
              _label,
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w600,
                color: _dotColor,
                letterSpacing: 0.3,
              ),
            ),
            const SizedBox(width: 6),
            Expanded(
              child: Text(
                '· ${AppConfig.baseUrl}',
                style: const TextStyle(
                  fontSize: 11,
                  color: AppTokens.textMuted,
                ),
                overflow: TextOverflow.ellipsis,
              ),
            ),
            maunIconBtn(
              icon: Icons.edit_rounded,
              color: AppTokens.textSecondary,
              size: 16,
              onTap: onEditUrl,
              tooltip: 'Edit URL',
            ),
          ],
        ),
      ),
    );
  }
}
