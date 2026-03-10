// ─────────────────────────────────────────────────────────────────────────────
// Design tokens — single source of truth
// ─────────────────────────────────────────────────────────────────────────────

import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

class AppTokens {
  AppTokens._();

  // Base palette
  static const Color bgDeep    = Color(0xFF0A0A0F);
  static const Color bgCard    = Color(0xFF13131A);
  static const Color bgElevated= Color(0xFF1C1C26);
  static const Color bgInput   = Color(0xFF18181F);
  static const Color border    = Color(0xFF2A2A38);
  static const Color borderFocus = Color(0xFF5B5BFF);

  // Accent
  static const Color accent    = Color(0xFF5B5BFF);
  static const Color accentSoft= Color(0xFF7B7BFF);
  static const Color gold      = Color(0xFFFFB940);
  static const Color goldSoft  = Color(0xFFFFD080);
  static const Color teal      = Color(0xFF00D4AA);
  static const Color tealSoft  = Color(0xFF00EEBB);
  static const Color blue      = Color(0xFF43ABDF);
  static const Color blueSoft  = Color(0xFF70C5F0);
  static const Color danger    = Color(0xFFFF4D4D);
  static const Color orange     = Color(0xFFFF8C42);

  // Text
  static const Color textPrimary   = Color(0xFFF0F0FF);
  static const Color textSecondary = Color(0xFF8888AA);
  static const Color textMuted     = Color(0xFF55556A);

  // Radius
  static const double radiusSm  = 10;
  static const double radiusMd  = 14;
  static const double radiusLg  = 20;
  static const double radiusXl  = 28;

  // Spacing
  static const double spaceSm  = 8;
  static const double spaceMd  = 16;
  static const double spaceLg  = 24;
  static const double spaceXl  = 32;
}

// ─────────────────────────────────────────────────────────────────────────────
// Configuration
// ─────────────────────────────────────────────────────────────────────────────

class AppConfig {
  AppConfig._();
  static String baseUrl = 'http://192.168.1.10:8080';
  static const String modelName = 'gemini-pro';
  static const _kUrlKey = 'server_base_url';

  static Future<void> loadSavedUrl() async {
    final prefs = await SharedPreferences.getInstance();
    final saved = prefs.getString(_kUrlKey);
    if (saved != null && saved.isNotEmpty) baseUrl = saved;
  }

  static Future<void> saveUrl(String url) async {
    baseUrl = url;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_kUrlKey, url);
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Domain — TextEntry
// ─────────────────────────────────────────────────────────────────────────────

class TextEntry {
  const TextEntry({
    required this.id,
    required this.text,
    required this.createdAt,
    this.label = '',
  });

  final String id;
  final String text;
  final DateTime createdAt;
  final String label;

  TextEntry copyWith({String? text, String? label}) => TextEntry(
        id: id,
        text: text ?? this.text,
        createdAt: createdAt,
        label: label ?? this.label,
      );

  Map<String, dynamic> toJson() => {
        'id': id,
        'text': text,
        'createdAt': createdAt.toIso8601String(),
        'label': label,
      };

  factory TextEntry.fromJson(Map<String, dynamic> j) => TextEntry(
        id: j['id'] as String,
        text: j['text'] as String,
        createdAt: DateTime.parse(j['createdAt'] as String),
        label: (j['label'] as String?) ?? '',
      );

  factory TextEntry.create(String text, {String label = ''}) => TextEntry(
        id: DateTime.now().millisecondsSinceEpoch.toString(),
        text: text,
        createdAt: DateTime.now(),
        label: label,
      );
}

// ─────────────────────────────────────────────────────────────────────────────
// Services (unchanged logic)
// ─────────────────────────────────────────────────────────────────────────────

class TextHistoryService {
  TextHistoryService._();
  static const _kKey = 'text_history';
  static const _kMaxEntries = 50;

  static Future<List<TextEntry>> load() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_kKey);
    if (raw == null || raw.isEmpty) return [];
    final list = jsonDecode(raw) as List;
    return list.map((e) => TextEntry.fromJson(e as Map<String, dynamic>)).toList();
  }

  static Future<void> record(String text) async {
    if (text.trim().isEmpty) return;
    final entries = await load();
    entries.removeWhere((e) => e.text.trim() == text.trim());
    entries.insert(0, TextEntry.create(text));
    await _persist(entries.take(_kMaxEntries).toList());
  }

  static Future<void> delete(String id) async {
    final entries = await load();
    entries.removeWhere((e) => e.id == id);
    await _persist(entries);
  }

  static Future<void> clear() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_kKey);
  }

  static Future<void> _persist(List<TextEntry> entries) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_kKey, jsonEncode(entries.map((e) => e.toJson()).toList()));
  }
}

class SavedTextsService {
  SavedTextsService._();
  static const _kKey = 'saved_texts';

  static Future<List<TextEntry>> load() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_kKey);
    if (raw == null || raw.isEmpty) return [];
    final list = jsonDecode(raw) as List;
    return list.map((e) => TextEntry.fromJson(e as Map<String, dynamic>)).toList();
  }

  static Future<bool> isSaved(String text) async {
    final entries = await load();
    return entries.any((e) => e.text.trim() == text.trim());
  }

  static Future<void> save(String text, {String label = ''}) async {
    if (text.trim().isEmpty) return;
    final entries = await load();
    if (entries.any((e) => e.text.trim() == text.trim())) return;
    entries.insert(0, TextEntry.create(text, label: label));
    await _persist(entries);
  }

  static Future<void> updateLabel(String id, String label) async {
    final entries = await load();
    final idx = entries.indexWhere((e) => e.id == id);
    if (idx == -1) return;
    entries[idx] = entries[idx].copyWith(label: label);
    await _persist(entries);
  }

  static Future<void> delete(String id) async {
    final entries = await load();
    entries.removeWhere((e) => e.id == id);
    await _persist(entries);
  }

  static Future<void> clear() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_kKey);
  }

  static Future<void> _persist(List<TextEntry> entries) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_kKey, jsonEncode(entries.map((e) => e.toJson()).toList()));
  }
}
