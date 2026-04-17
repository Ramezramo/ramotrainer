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
  static const Color bgSurface= Color(0xFF1C1C26);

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
  static String baseUrl = 'http://192.168.1.8:8080';
  static const String modelName = 'gemini-pro';
  static const _kUrlKey = 'server_base_url';
// ── Learning language ────────────────────────────────────────────────────────
static const _kLearningLang = 'learning_lang';
static String learningLang = 'de'; // 'de' | 'en'

static Future<void> loadLearningLang() async {
  final prefs = await SharedPreferences.getInstance();
  learningLang = prefs.getString(_kLearningLang) ?? 'de';
}


static Future<void> saveLearningLang(String lang) async {
  learningLang = lang; // ← update static field immediately
  final prefs = await SharedPreferences.getInstance();
  await prefs.setString('learning_lang', lang);
}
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
