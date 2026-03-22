import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:ramotrainer/consts.dart';
import 'package:ramotrainer/main_file_api_service.dart';

class GeminiSettingsScreen extends StatefulWidget {
  const GeminiSettingsScreen({super.key});

  @override
  State<GeminiSettingsScreen> createState() => _GeminiSettingsScreenState();
}

class _GeminiSettingsScreenState extends State<GeminiSettingsScreen> {
  AiHostMode _hostMode = AiHostMode.customServer;

  /// Raw list stored in prefs — may contain section-label strings (not starting with AIza)
  List<String> _tokens = [];
  int _activeIndex = 0;
  bool _loading = true;

  // ── Selection state ────────────────────────────────────────────────────────
  bool _selectMode = false;
  final Set<int> _selected = {};

  bool _isKey(String t) => t.trimLeft().startsWith('AIza');

  List<int> get _keyIndices => [
        for (int i = 0; i < _tokens.length; i++)
          if (_isKey(_tokens[i])) i,
      ];

  bool get _allSelected =>
      _keyIndices.isNotEmpty &&
      _keyIndices.every((i) => _selected.contains(i));

  void _enterSelectMode(int idx) {
    HapticFeedback.mediumImpact();
    setState(() {
      _selectMode = true;
      _selected.add(idx);
    });
  }

  void _exitSelectMode() {
    setState(() {
      _selectMode = false;
      _selected.clear();
    });
  }

  void _toggleSelect(int idx) {
    setState(() {
      if (_selected.contains(idx)) {
        _selected.remove(idx);
        if (_selected.isEmpty) _selectMode = false;
      } else {
        _selected.add(idx);
      }
    });
  }

  void _toggleSelectAll() {
    setState(() {
      if (_allSelected) {
        _selected.clear();
        _selectMode = false;
      } else {
        _selected.addAll(_keyIndices);
      }
    });
  }

  // ── Load / save ────────────────────────────────────────────────────────────

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final mode = await GeminiTokenManager.loadHostMode();
    final tokens = await GeminiTokenManager.loadTokens();
    final idx = await GeminiTokenManager.loadIndex();
    if (!mounted) return;
    setState(() {
      _hostMode = mode;
      _tokens = List.from(tokens);
      _activeIndex = idx.clamp(0, tokens.isEmpty ? 0 : tokens.length - 1);
      _loading = false;
    });
  }

  Future<void> _setHostMode(AiHostMode mode) async {
    await GeminiTokenManager.saveHostMode(mode);
    setState(() => _hostMode = mode);
  }

  // ── Add single ─────────────────────────────────────────────────────────────

  Future<void> _addToken() async {
    final ctrl = TextEditingController();
    final result = await showDialog<String>(
      context: context,
      builder: (ctx) => _TokenDialog(controller: ctrl),
    );
    if (result == null || result.isEmpty) return;
    final updated = [..._tokens, result];
    await GeminiTokenManager.saveTokens(updated);
    setState(() => _tokens = updated);
    _showSnack('Token added ✓');
  }

  // ── Bulk add ───────────────────────────────────────────────────────────────

  Future<void> _bulkAddTokens() async {
    final ctrl = TextEditingController();
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: AppTokens.bgCard,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppTokens.radiusLg),
          side: const BorderSide(color: AppTokens.border),
        ),
        title: const Row(
          children: [
            Icon(Icons.key_rounded, color: AppTokens.teal, size: 20),
            SizedBox(width: 10),
            Text(
              'Bulk Add API Keys',
              style: TextStyle(
                  color: AppTokens.textPrimary,
                  fontSize: 16,
                  fontWeight: FontWeight.w700),
            ),
          ],
        ),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'Paste keys (and optional section labels) separated by >>>',
              style: TextStyle(fontSize: 12, color: AppTokens.textSecondary),
            ),
            const SizedBox(height: 4),
            const Text(
              'Non-AIza entries become section headers.\n'
              'Example: Work>>>AIzaKey1>>>AIzaKey2>>>Personal>>>AIzaKey3',
              style: TextStyle(
                  fontSize: 11,
                  color: AppTokens.textMuted,
                  fontStyle: FontStyle.italic),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: ctrl,
              autofocus: true,
              maxLines: 4,
              style: const TextStyle(
                  color: AppTokens.textPrimary,
                  fontSize: 12,
                  fontFamily: 'monospace'),
              decoration: InputDecoration(
                hintText: 'SectionName>>>AIza...>>>AIza...',
                hintStyle:
                    const TextStyle(color: AppTokens.textMuted, fontSize: 11),
                filled: true,
                fillColor: AppTokens.bgDeep,
                border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(AppTokens.radiusSm),
                    borderSide: const BorderSide(color: AppTokens.border)),
                enabledBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(AppTokens.radiusSm),
                    borderSide: const BorderSide(color: AppTokens.border)),
                focusedBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(AppTokens.radiusSm),
                    borderSide:
                        const BorderSide(color: AppTokens.teal, width: 1.5)),
              ),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel',
                style: TextStyle(color: AppTokens.textSecondary)),
          ),
          ElevatedButton(
            onPressed: () => Navigator.pop(ctx, true),
            style: ElevatedButton.styleFrom(
              backgroundColor: AppTokens.teal.withOpacity(0.15),
              foregroundColor: AppTokens.teal,
              elevation: 0,
              side: BorderSide(color: AppTokens.teal.withOpacity(0.35)),
              shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(AppTokens.radiusSm)),
            ),
            child: const Text('Add Keys',
                style: TextStyle(fontWeight: FontWeight.w700)),
          ),
        ],
      ),
    );

    if (confirmed != true) return;
    final parsed = GeminiTokenManager.parseBulkTokens(ctrl.text);
    if (parsed.isEmpty) return;
    final existingKeys = _tokens.toSet();
    final toAdd = parsed.where((t) => !existingKeys.contains(t)).toList();
    final merged = [..._tokens, ...toAdd];
    await GeminiTokenManager.saveTokens(merged);
    setState(() => _tokens = merged);
    final keyCount = toAdd.where(_isKey).length;
    final labelCount = toAdd.where((t) => !_isKey(t)).length;
    _showSnack(
        '$keyCount key(s)${labelCount > 0 ? ' + $labelCount label(s)' : ''} added ✓');
  }

  // ── Delete ─────────────────────────────────────────────────────────────────

  Future<void> _deleteToken(int idx) async {
    final confirmed = await _confirm('Delete this item?');
    if (!confirmed) return;
    final updated = [..._tokens]..removeAt(idx);
    await GeminiTokenManager.saveTokens(updated);
    final newActive = await GeminiTokenManager.loadIndex();
    setState(() {
      _tokens = updated;
      _activeIndex = newActive;
      _selected.remove(idx);
      if (_selected.isEmpty) _selectMode = false;
    });
    _showSnack('Deleted');
  }

  Future<void> _deleteSelected() async {
    if (_selected.isEmpty) return;
    final count = _selected.length;
    final confirmed = await _confirm('Delete $count selected item(s)?');
    if (!confirmed) return;

    final indices = _selected.toList()..sort((a, b) => b.compareTo(a));
    final updated = [..._tokens];
    for (final i in indices) {
      updated.removeAt(i);
    }
    await GeminiTokenManager.saveTokens(updated);
    final newActive = await GeminiTokenManager.loadIndex();
    setState(() {
      _tokens = updated;
      _activeIndex = newActive;
      _selected.clear();
      _selectMode = false;
    });
    _showSnack('$count item(s) deleted');
  }

  Future<void> _resetRotation() async {
    await GeminiTokenManager.resetIndex();
    setState(() => _activeIndex = 0);
    _showSnack('Rotation reset — back to key 1');
  }

  // ── Helpers ────────────────────────────────────────────────────────────────

  void _showSnack(String msg) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(msg), duration: const Duration(seconds: 2)),
    );
  }

  Future<bool> _confirm(String msg) async {
    final result = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: AppTokens.bgCard,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppTokens.radiusLg),
          side: const BorderSide(color: AppTokens.border),
        ),
        title: Text(msg,
            style: const TextStyle(
                color: AppTokens.textPrimary,
                fontSize: 16,
                fontWeight: FontWeight.w700)),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel',
                style: TextStyle(color: AppTokens.textSecondary)),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Delete',
                style: TextStyle(color: AppTokens.danger)),
          ),
        ],
      ),
    );
    return result ?? false;
  }

  // ── Build ──────────────────────────────────────────────────────────────────

  @override
  Widget build(BuildContext context) {
    return PopScope(
      // Exit select mode on back press instead of leaving the screen
      canPop: !_selectMode,
      onPopInvoked: (didPop) {
        if (!didPop && _selectMode) _exitSelectMode();
      },
      child: Scaffold(
        backgroundColor: AppTokens.bgDeep,
        appBar: _selectMode ? _buildSelectAppBar() : _buildNormalAppBar(),
        body: _loading
            ? const Center(
                child: CircularProgressIndicator(
                    color: AppTokens.accent, strokeWidth: 2))
            : ListView(
                padding: const EdgeInsets.fromLTRB(20, 24, 20, 40),
                children: [
                  if (!_selectMode) ...[
                    _buildHostToggle(),
                    const SizedBox(height: 28),
                  ],
                  if (_hostMode == AiHostMode.gemini)
                    _buildGeminiSection()
                  else if (!_selectMode)
                    _buildCustomServerNote(),
                ],
              ),
      ),
    );
  }

  // ── App bars ───────────────────────────────────────────────────────────────

  PreferredSizeWidget _buildNormalAppBar() {
    return AppBar(
      backgroundColor: AppTokens.bgDeep,
      foregroundColor: AppTokens.textPrimary,
      elevation: 0,
      title: const Text(
        'AI Host Settings',
        style: TextStyle(
            fontSize: 18,
            fontWeight: FontWeight.w700,
            color: AppTokens.textPrimary),
      ),
      bottom: PreferredSize(
        preferredSize: const Size.fromHeight(1),
        child: Container(height: 1, color: AppTokens.border),
      ),
    );
  }

  PreferredSizeWidget _buildSelectAppBar() {
    return AppBar(
      backgroundColor: AppTokens.bgDeep,
      foregroundColor: AppTokens.textPrimary,
      elevation: 0,
      leading: IconButton(
        icon: const Icon(Icons.close_rounded),
        onPressed: _exitSelectMode,
        tooltip: 'Cancel',
      ),
      title: Text(
        _selected.isEmpty ? 'Select items' : '${_selected.length} selected',
        style: const TextStyle(
            fontSize: 17,
            fontWeight: FontWeight.w700,
            color: AppTokens.textPrimary),
      ),
      actions: [
        // Select all / deselect all
        TextButton(
          onPressed: _toggleSelectAll,
          child: Text(
            _allSelected ? 'None' : 'All',
            style: const TextStyle(
                color: AppTokens.teal,
                fontWeight: FontWeight.w700,
                fontSize: 14),
          ),
        ),
        // Delete selected
        if (_selected.isNotEmpty)
          IconButton(
            icon: const Icon(Icons.delete_sweep_rounded),
            color: AppTokens.danger,
            tooltip: 'Delete selected',
            onPressed: _deleteSelected,
          ),
        const SizedBox(width: 4),
      ],
      bottom: PreferredSize(
        preferredSize: const Size.fromHeight(1),
        child: Container(height: 1, color: AppTokens.border),
      ),
    );
  }

  // ── Host toggle ────────────────────────────────────────────────────────────

  Widget _buildHostToggle() {
    return _Section(
      title: 'AI HOST',
      child: Column(
        children: [
          _HostOption(
            icon: Icons.dns_rounded,
            label: 'Custom Server',
            subtitle: 'Your local or remote proxy server',
            color: AppTokens.accent,
            selected: _hostMode == AiHostMode.customServer,
            onTap: () => _setHostMode(AiHostMode.customServer),
          ),
          const SizedBox(height: 10),
          _HostOption(
            icon: Icons.auto_awesome_rounded,
            label: 'Google Gemini API',
            subtitle: 'Direct connection using your API keys',
            color: AppTokens.teal,
            selected: _hostMode == AiHostMode.gemini,
            onTap: () => _setHostMode(AiHostMode.gemini),
          ),
        ],
      ),
    );
  }

  // ── Gemini section ─────────────────────────────────────────────────────────

  Widget _buildGeminiSection() {
    final keyCount = _keyIndices.length;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        // Info banner — hide in select mode to save space
        if (!_selectMode) ...[
          Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: AppTokens.teal.withOpacity(0.08),
              borderRadius: BorderRadius.circular(AppTokens.radiusMd),
              border: Border.all(color: AppTokens.teal.withOpacity(0.25)),
            ),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: const [
                Icon(Icons.info_outline_rounded,
                    color: AppTokens.teal, size: 16),
                SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Multi-Token Rotation',
                        style: TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w700,
                            color: AppTokens.teal),
                      ),
                      SizedBox(height: 4),
                      Text(
                        'Add multiple API keys. When one hits its quota limit (429), '
                        'the app automatically switches to the next key. '
                        'Get free keys at aistudio.google.com.',
                        style: TextStyle(
                            fontSize: 12,
                            color: AppTokens.textSecondary,
                            height: 1.5),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 20),
        ],

        _Section(
          title: 'API KEYS  ($keyCount)',
          trailing: (!_selectMode && _tokens.isNotEmpty)
              ? GestureDetector(
                  onTap: _resetRotation,
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                        horizontal: 10, vertical: 4),
                    decoration: BoxDecoration(
                      color: AppTokens.orange.withOpacity(0.12),
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(
                          color: AppTokens.orange.withOpacity(0.3)),
                    ),
                    child: const Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(Icons.refresh_rounded,
                            size: 12, color: AppTokens.orange),
                        SizedBox(width: 4),
                        Text(
                          'Reset rotation',
                          style: TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.w600,
                              color: AppTokens.orange),
                        ),
                      ],
                    ),
                  ),
                )
              : null,
          child: Column(
            children: [
              // Long-press hint
              if (!_selectMode && keyCount > 0)
                Padding(
                  padding: const EdgeInsets.only(bottom: 10),
                  child: Row(
                    children: const [
                      Icon(Icons.touch_app_rounded,
                          size: 12, color: AppTokens.textMuted),
                      SizedBox(width: 6),
                      Text(
                        'Long-press a key to select',
                        style: TextStyle(
                            fontSize: 11, color: AppTokens.textMuted),
                      ),
                    ],
                  ),
                ),

              // Token tiles
              if (_tokens.isEmpty)
                _EmptyState(
                  icon: Icons.key_rounded,
                  message: 'No API keys yet.\nTap + to add your first key.',
                )
              else
                ...List.generate(_tokens.length, (i) {
                  final t = _tokens[i];
                  return _isKey(t)
                      ? _buildKeyTile(i)
                      : _buildSectionLabel(i, t);
                }),

              // Add buttons — hidden in select mode
              if (!_selectMode) ...[
                const SizedBox(height: 10),
                Row(
                  children: [
                    Expanded(child: _AddTokenButton(onTap: _addToken)),
                    const SizedBox(width: 8),
                    _BulkAddButton(onTap: _bulkAddTokens),
                  ],
                ),
              ],
            ],
          ),
        ),
      ],
    );
  }

  // ── Section label tile ─────────────────────────────────────────────────────

  Widget _buildSectionLabel(int idx, String label) {
    return Padding(
      padding: const EdgeInsets.only(top: 4, bottom: 4),
      child: Row(
        children: [
          Expanded(
            child: Container(
              padding:
                  const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
              decoration: BoxDecoration(
                color: AppTokens.accent.withOpacity(0.07),
                borderRadius: BorderRadius.circular(AppTokens.radiusSm),
                border:
                    Border.all(color: AppTokens.accent.withOpacity(0.2)),
              ),
              child: Row(
                children: [
                  const Icon(Icons.label_outline_rounded,
                      size: 14, color: AppTokens.accent),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      label.trim(),
                      style: const TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                        color: AppTokens.accent,
                        letterSpacing: 0.5,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
          if (!_selectMode)
            IconButton(
              icon: const Icon(Icons.delete_outline_rounded, size: 15),
              color: AppTokens.danger.withOpacity(0.6),
              tooltip: 'Delete section label',
              onPressed: () => _deleteToken(idx),
            ),
        ],
      ),
    );
  }

  // ── Key tile ───────────────────────────────────────────────────────────────

  Widget _buildKeyTile(int idx) {
    final token = _tokens[idx];
    final isActive = idx == _activeIndex;
    final isSelected = _selected.contains(idx);
    final trimmed = token.trim();
    final masked = trimmed.length > 12
        ? '${trimmed.substring(0, 6)}••••••${trimmed.substring(trimmed.length - 4)}'
        : '••••••';

    return GestureDetector(
      onTap: () {
        if (_selectMode) {
          _toggleSelect(idx);
        } else {
          GeminiTokenManager.setIndex(idx).then((_) {
            setState(() => _activeIndex = idx);
            _showSnack('Switched to key ${_keyIndices.indexOf(idx) + 1}');
          });
        }
      },
      onLongPress: () {
        if (!_selectMode) _enterSelectMode(idx);
      },
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 150),
        margin: const EdgeInsets.only(bottom: 8),
        padding: const EdgeInsets.fromLTRB(14, 10, 8, 10),
        decoration: BoxDecoration(
          color: isSelected
              ? AppTokens.danger.withOpacity(0.07)
              : isActive
                  ? AppTokens.teal.withOpacity(0.08)
                  : AppTokens.bgElevated,
          borderRadius: BorderRadius.circular(AppTokens.radiusMd),
          border: Border.all(
            color: isSelected
                ? AppTokens.danger.withOpacity(0.4)
                : isActive
                    ? AppTokens.teal.withOpacity(0.35)
                    : AppTokens.border,
            width: (isSelected || isActive) ? 1.5 : 1,
          ),
        ),
        child: Row(
          children: [
            // Checkbox — only visible in select mode
            if (_selectMode) ...[
              AnimatedContainer(
                duration: const Duration(milliseconds: 150),
                width: 20,
                height: 20,
                decoration: BoxDecoration(
                  color:
                      isSelected ? AppTokens.danger : Colors.transparent,
                  borderRadius: BorderRadius.circular(5),
                  border: Border.all(
                    color: isSelected
                        ? AppTokens.danger
                        : AppTokens.textMuted,
                    width: 1.5,
                  ),
                ),
                child: isSelected
                    ? const Icon(Icons.check_rounded,
                        size: 13, color: Colors.white)
                    : null,
              ),
              const SizedBox(width: 10),
            ],

            // Index badge
            Container(
              width: 26,
              height: 26,
              decoration: BoxDecoration(
                color: isActive
                    ? AppTokens.teal.withOpacity(0.18)
                    : AppTokens.border.withOpacity(0.4),
                borderRadius: BorderRadius.circular(6),
              ),
              child: Center(
                child: Text(
                  '${_keyIndices.indexOf(idx) + 1}',
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w800,
                    color: isActive ? AppTokens.teal : AppTokens.textMuted,
                  ),
                ),
              ),
            ),
            const SizedBox(width: 10),

            // Masked key + status
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    masked,
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                      color: isActive
                          ? AppTokens.textPrimary
                          : AppTokens.textSecondary,
                      fontFamily: 'monospace',
                      letterSpacing: 0.5,
                    ),
                  ),
                  if (isActive)
                    const Text('Active now',
                        style: TextStyle(
                            fontSize: 10,
                            fontWeight: FontWeight.w600,
                            color: AppTokens.teal))
                  else
                    const Text('Tap to activate',
                        style: TextStyle(
                            fontSize: 10, color: AppTokens.textMuted)),
                ],
              ),
            ),

            // Normal mode: copy + delete buttons
            if (!_selectMode) ...[
              IconButton(
                icon: const Icon(Icons.copy_rounded, size: 16),
                color: AppTokens.textMuted,
                tooltip: 'Copy key',
                onPressed: () {
                  Clipboard.setData(ClipboardData(text: trimmed));
                  _showSnack('Copied to clipboard');
                },
              ),
              IconButton(
                icon: const Icon(Icons.delete_outline_rounded, size: 16),
                color: AppTokens.danger,
                tooltip: 'Delete',
                onPressed: () => _deleteToken(idx),
              ),
            ],
          ],
        ),
      ),
    );
  }

  // ── Custom server note ─────────────────────────────────────────────────────

  Widget _buildCustomServerNote() {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: AppTokens.bgCard,
        borderRadius: BorderRadius.circular(AppTokens.radiusMd),
        border: Border.all(color: AppTokens.border),
      ),
      child: const Row(
        children: [
          Icon(Icons.dns_rounded, color: AppTokens.accent, size: 20),
          SizedBox(width: 12),
          Expanded(
            child: Text(
              'Using your custom server. Configure the server URL in the main screen.',
              style: TextStyle(
                  fontSize: 13,
                  color: AppTokens.textSecondary,
                  height: 1.5),
            ),
          ),
        ],
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Sub-widgets
// ─────────────────────────────────────────────────────────────────────────────

class _Section extends StatelessWidget {
  const _Section({required this.title, required this.child, this.trailing});
  final String title;
  final Widget child;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Text(title,
                style: const TextStyle(
                    fontSize: 10,
                    fontWeight: FontWeight.w700,
                    color: AppTokens.textMuted,
                    letterSpacing: 1.2)),
            if (trailing != null) ...[const Spacer(), trailing!],
          ],
        ),
        const SizedBox(height: 12),
        child,
      ],
    );
  }
}

class _HostOption extends StatelessWidget {
  const _HostOption({
    required this.icon,
    required this.label,
    required this.subtitle,
    required this.color,
    required this.selected,
    required this.onTap,
  });
  final IconData icon;
  final String label;
  final String subtitle;
  final Color color;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 180),
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: selected ? color.withOpacity(0.08) : AppTokens.bgCard,
          borderRadius: BorderRadius.circular(AppTokens.radiusMd),
          border: Border.all(
            color: selected ? color.withOpacity(0.5) : AppTokens.border,
            width: selected ? 1.5 : 1,
          ),
        ),
        child: Row(
          children: [
            Container(
              padding: const EdgeInsets.all(8),
              decoration: BoxDecoration(
                color: color.withOpacity(0.12),
                borderRadius: BorderRadius.circular(9),
              ),
              child: Icon(icon, color: color, size: 18),
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(label,
                      style: TextStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.w700,
                          color: selected
                              ? AppTokens.textPrimary
                              : AppTokens.textSecondary)),
                  Text(subtitle,
                      style: const TextStyle(
                          fontSize: 11, color: AppTokens.textMuted)),
                ],
              ),
            ),
            AnimatedContainer(
              duration: const Duration(milliseconds: 180),
              width: 20,
              height: 20,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: selected ? color : Colors.transparent,
                border: Border.all(
                    color: selected ? color : AppTokens.border, width: 2),
              ),
              child: selected
                  ? const Icon(Icons.check_rounded,
                      size: 12, color: Colors.white)
                  : null,
            ),
          ],
        ),
      ),
    );
  }
}

class _AddTokenButton extends StatelessWidget {
  const _AddTokenButton({required this.onTap});
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 12),
        decoration: BoxDecoration(
          color: AppTokens.bgElevated,
          borderRadius: BorderRadius.circular(AppTokens.radiusMd),
          border: Border.all(color: AppTokens.teal.withOpacity(0.3)),
        ),
        child: const Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(Icons.add_rounded, color: AppTokens.teal, size: 18),
            SizedBox(width: 8),
            Text('Add API Key',
                style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                    color: AppTokens.teal)),
          ],
        ),
      ),
    );
  }
}

class _BulkAddButton extends StatelessWidget {
  const _BulkAddButton({required this.onTap});
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        padding:
            const EdgeInsets.symmetric(vertical: 12, horizontal: 14),
        decoration: BoxDecoration(
          color: AppTokens.bgElevated,
          borderRadius: BorderRadius.circular(AppTokens.radiusMd),
          border: Border.all(color: AppTokens.teal.withOpacity(0.3)),
        ),
        child: const Row(
          children: [
            Icon(Icons.playlist_add_rounded,
                color: AppTokens.teal, size: 18),
            SizedBox(width: 6),
            Text('Bulk Add',
                style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                    color: AppTokens.teal)),
          ],
        ),
      ),
    );
  }
}

class _EmptyState extends StatelessWidget {
  const _EmptyState({required this.icon, required this.message});
  final IconData icon;
  final String message;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 24),
      child: Column(
        children: [
          Icon(icon, color: AppTokens.textMuted, size: 32),
          const SizedBox(height: 10),
          Text(message,
              textAlign: TextAlign.center,
              style: const TextStyle(
                  fontSize: 13, color: AppTokens.textMuted, height: 1.5)),
        ],
      ),
    );
  }
}

class _TokenDialog extends StatelessWidget {
  const _TokenDialog({required this.controller});
  final TextEditingController controller;

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      backgroundColor: AppTokens.bgCard,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(AppTokens.radiusLg),
        side: const BorderSide(color: AppTokens.border),
      ),
      title: const Row(
        children: [
          Icon(Icons.key_rounded, color: AppTokens.teal, size: 20),
          SizedBox(width: 10),
          Text('Add Gemini API Key',
              style: TextStyle(
                  color: AppTokens.textPrimary,
                  fontSize: 16,
                  fontWeight: FontWeight.w700)),
        ],
      ),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text('Paste your key from aistudio.google.com',
              style:
                  TextStyle(fontSize: 12, color: AppTokens.textSecondary)),
          const SizedBox(height: 12),
          TextField(
            controller: controller,
            autofocus: true,
            obscureText: true,
            style: const TextStyle(
                color: AppTokens.textPrimary,
                fontSize: 14,
                fontFamily: 'monospace'),
            decoration: InputDecoration(
              hintText: 'AIza...',
              hintStyle: const TextStyle(color: AppTokens.textMuted),
              filled: true,
              fillColor: AppTokens.bgDeep,
              border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(AppTokens.radiusSm),
                  borderSide: const BorderSide(color: AppTokens.border)),
              enabledBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(AppTokens.radiusSm),
                  borderSide: const BorderSide(color: AppTokens.border)),
              focusedBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(AppTokens.radiusSm),
                  borderSide: const BorderSide(
                      color: AppTokens.teal, width: 1.5)),
            ),
            onSubmitted: (_) =>
                Navigator.pop(context, controller.text.trim()),
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context, null),
          child: const Text('Cancel',
              style: TextStyle(color: AppTokens.textSecondary)),
        ),
        ElevatedButton(
          onPressed: () =>
              Navigator.pop(context, controller.text.trim()),
          style: ElevatedButton.styleFrom(
            backgroundColor: AppTokens.teal.withOpacity(0.15),
            foregroundColor: AppTokens.teal,
            elevation: 0,
            side: BorderSide(color: AppTokens.teal.withOpacity(0.35)),
            shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(AppTokens.radiusSm)),
          ),
          child: const Text('Add Key',
              style: TextStyle(fontWeight: FontWeight.w700)),
        ),
      ],
    );
  }
}