import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:lute_for_mobile/features/settings/providers/settings_provider.dart';
import 'package:lute_for_mobile/features/stats/providers/stats_provider.dart';
import 'package:lute_for_mobile/features/stats/models/language_stats.dart';
import 'package:lute_for_mobile/features/stats/providers/terms_added_today_provider.dart';
import 'package:lute_for_mobile/features/terms/providers/terms_provider.dart';
import '../providers/reader_provider.dart';

/// Motivational milestone banners shown while reading.
///
/// The overlay is a no-op when the user has disabled motivational banners
/// or turned off the reader stats bar (the performance toggle that gates
/// stats fetching in the reader). It reuses the reader stats bar's providers
/// (words read today, words known) and the shared "terms added today"
/// provider (which counts `WoCreated` by local date, shared with the stats
/// page). Checks re-run on relevant events (page navigation updates stats,
/// marking/adding a term bumps [newTermSignalProvider]) rather than on a
/// constant timer.
class MotivationalBannerOverlay extends ConsumerStatefulWidget {
  const MotivationalBannerOverlay({super.key});

  @override
  ConsumerState<MotivationalBannerOverlay> createState() =>
      _MotivationalBannerOverlayState();
}

class _MotivationalBannerOverlayState
    extends ConsumerState<MotivationalBannerOverlay> {
  static const Duration _dismissAfter = Duration(seconds: 4);
  static const Duration _termsCooldown = Duration(seconds: 60);

  static const List<int> _termMilestones = [100, 250, 500, 1000];
  static const List<int> _wordMilestones = [1000, 5000, 10000];

  // Persistence keys (track which milestones have already been shown).
  static const _kTermsTodayLevel = 'motiv_terms_today_level';
  static const _kTermsTodayDate = 'motiv_terms_today_date';
  static const _kTermsRecordDate = 'motiv_terms_record_date';
  static const _kTermsBest = 'motiv_terms_best';
  static const _kWordsTodayLevel = 'motiv_words_today_level';
  static const _kWordsTodayDate = 'motiv_words_today_date';
  static const _kWordsRecordDate = 'motiv_words_record_date';
  static const _kWordsBest = 'motiv_words_best';
  static const _kKnownBucket = 'motiv_known_bucket';

  String? _message;
  IconData _icon = Icons.emoji_events;
  Timer? _dismissTimer;
  bool _checkInProgress = false;
  DateTime _lastTermsFetch = DateTime.fromMillisecondsSinceEpoch(0);

  bool _termsCooldownElapsed() {
    final now = DateTime.now();
    if (now.difference(_lastTermsFetch) >= _termsCooldown) {
      _lastTermsFetch = now;
      return true;
    }
    return false;
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _scheduleCheck());
  }

  @override
  void dispose() {
    _dismissTimer?.cancel();
    super.dispose();
  }

  bool get _bannersActive {
    final settings = ref.read(settingsProvider);
    return settings.enableMotivationalBanners && settings.showStatsBar;
  }

  int? _currentLangId() {
    final pageData = ref.read(readerProvider).pageData;
    if (pageData != null) {
      for (final paragraph in pageData.paragraphs) {
        for (final item in paragraph.textItems) {
          if (item.langId != null && item.langId != 0) {
            return item.langId;
          }
        }
      }
    }
    return ref.read(settingsProvider).currentBookLangId;
  }

  void _scheduleCheck() {
    if (!_bannersActive) return;
    WidgetsBinding.instance.addPostFrameCallback((_) => _check());
  }

  @override
  Widget build(BuildContext context) {
    ref.listen(statsProvider, (prev, next) => _scheduleCheck());
    ref.listen(termsProvider, (prev, next) => _scheduleCheck());
    ref.listen(newTermSignalProvider, (prev, next) => _scheduleCheck());

    if (!_bannersActive) return const SizedBox.shrink();

    final message = _message;
    if (message == null) return const SizedBox.shrink();

    return Align(
      alignment: Alignment.topCenter,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
        child: AnimatedSwitcher(
          duration: const Duration(milliseconds: 250),
          transitionBuilder: (child, animation) => FadeTransition(
            opacity: animation,
            child: SlideTransition(
              position: Tween<Offset>(
                begin: const Offset(0, -0.4),
                end: Offset.zero,
              ).animate(animation),
              child: child,
            ),
          ),
          child: Material(
            key: ValueKey(message),
            elevation: 6,
            borderRadius: BorderRadius.circular(16),
            color: Colors.green.shade700,
            child: Container(
              constraints: const BoxConstraints(maxWidth: 420),
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(_icon, color: Colors.white),
                  const SizedBox(width: 12),
                  Flexible(
                    child: Text(
                      message,
                      style: Theme.of(
                        context,
                      ).textTheme.titleSmall?.copyWith(color: Colors.white),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Future<void> _check() async {
    if (_checkInProgress) return;
    _checkInProgress = true;
    try {
      if (!_bannersActive) return;

      final statsValue = ref.read(statsProvider).value;
      if (statsValue == null) return;

      final today = DateTime.now();
      final todayKey = _todayKey(today);
      final prefs = await SharedPreferences.getInstance();

      // Words read today + record, from the reader stats bar data.
      final todayWords = _sumTodayWords(statsValue.languages, today);
      final maxDayWords = _maxDayWords(statsValue.languages, today);
      await _checkWordsToday(
        prefs: prefs,
        todayKey: todayKey,
        todayWords: todayWords,
        maxDayWords: maxDayWords,
      );

      // Words known (status 99), from the reader stats bar data.
      await _checkKnown(
        prefs: prefs,
        knownWords: ref.read(termsProvider).stats.status99,
      );

      // Terms added today, from the shared provider (counts `WoCreated` by
      // local date, so "today" ends at local midnight, not UTC). Cooldown
      // gated so invalidation from new term saves can't cause constant
      // (expensive) refetches.
      final langId = _currentLangId();
      if (langId != null &&
          ref.read(settingsProvider).autoLoadTermStatsCards &&
          _termsCooldownElapsed()) {
        final termsAsync = ref.read(termsAddedTodayProvider(langId));
        var termsToday = termsAsync.value;
        if (termsToday == null) {
          termsToday = await ref
              .read(termsAddedTodayProvider(langId).future)
              .timeout(
                const Duration(seconds: 30),
                onTimeout: () => const TermsAddedToday.empty(),
              );
        }
        await _checkTermsToday(
          prefs: prefs,
          todayKey: todayKey,
          termsToday: termsToday,
        );
      }
    } finally {
      _checkInProgress = false;
    }
  }

  Future<void> _checkWordsToday({
    required SharedPreferences prefs,
    required String todayKey,
    required int todayWords,
    required int maxDayWords,
  }) async {
    final storedDate = prefs.getString(_kWordsTodayDate) ?? '';
    var storedLevel = storedDate == todayKey
        ? (prefs.getInt(_kWordsTodayLevel) ?? 0)
        : 0;

    for (final milestone in _wordMilestones) {
      if (todayWords >= milestone && storedLevel < milestone) {
        _showBanner(
          icon: Icons.auto_stories,
          message: _wordMilestoneMessage(milestone),
        );
        storedLevel = milestone;
        await prefs.setInt(_kWordsTodayLevel, milestone);
        await prefs.setString(_kWordsTodayDate, todayKey);
      }
    }

    final recordShown = prefs.getString(_kWordsRecordDate) == todayKey;
    if (!recordShown && maxDayWords > 0 && todayWords > maxDayWords) {
      _showBanner(
        icon: Icons.emoji_events,
        message:
            'New reading record: ${_formatNumber(todayWords)} words in a day!',
      );
      await prefs.setString(_kWordsRecordDate, todayKey);
    }

    // Persist the best single-day word count so it's saved locally.
    final bestWords = todayWords > maxDayWords ? todayWords : maxDayWords;
    await prefs.setInt(_kWordsBest, bestWords);
  }

  Future<void> _checkTermsToday({
    required SharedPreferences prefs,
    required String todayKey,
    required TermsAddedToday termsToday,
  }) async {
    final storedDate = prefs.getString(_kTermsTodayDate) ?? '';
    var storedLevel = storedDate == todayKey
        ? (prefs.getInt(_kTermsTodayLevel) ?? 0)
        : 0;

    for (final milestone in _termMilestones) {
      if (termsToday.todayCount >= milestone && storedLevel < milestone) {
        _showBanner(
          icon: Icons.rate_review,
          message: _termMilestoneMessage(milestone),
        );
        storedLevel = milestone;
        await prefs.setInt(_kTermsTodayLevel, milestone);
        await prefs.setString(_kTermsTodayDate, todayKey);
      }
    }

    final recordShown = prefs.getString(_kTermsRecordDate) == todayKey;
    if (!recordShown &&
        termsToday.newRecord &&
        termsToday.todayCount >= _termMilestones.first) {
      _showBanner(
        icon: Icons.emoji_events,
        message:
            'New record: ${_formatNumber(termsToday.todayCount)} terms added in a day!',
      );
      await prefs.setString(_kTermsRecordDate, todayKey);
    }

    // Persist the best single-day term count so it's saved locally.
    await prefs.setInt(_kTermsBest, termsToday.record);
  }

  Future<void> _checkKnown({
    required SharedPreferences prefs,
    required int knownWords,
  }) async {
    if (knownWords < 1000) return;
    final bucket = knownWords ~/ 1000;
    final storedBucket = prefs.getInt(_kKnownBucket) ?? 0;
    if (bucket > storedBucket) {
      _showBanner(
        icon: Icons.school,
        message: 'You now know ${_formatNumber(bucket * 1000)} words!',
      );
      await prefs.setInt(_kKnownBucket, bucket);
    }
  }

  void _showBanner({required String message, required IconData icon}) {
    if (!mounted) return;
    _dismissTimer?.cancel();
    setState(() {
      _message = message;
      _icon = icon;
    });
    _dismissTimer = Timer(_dismissAfter, () {
      if (mounted) {
        setState(() => _message = null);
      }
    });
  }

  int _sumTodayWords(List<LanguageReadingStats> languages, DateTime today) {
    var total = 0;
    for (final langStats in languages) {
      total += _todayWordcountFor(langStats, today);
    }
    return total;
  }

  int _todayWordcountFor(LanguageReadingStats langStats, DateTime today) {
    for (final stat in langStats.dailyStats) {
      if (stat.date.year == today.year &&
          stat.date.month == today.month &&
          stat.date.day == today.day) {
        return stat.wordcount;
      }
    }
    return 0;
  }

  int _maxDayWords(List<LanguageReadingStats> languages, DateTime today) {
    var max = 0;
    for (final langStats in languages) {
      for (final stat in langStats.dailyStats) {
        final isToday =
            stat.date.year == today.year &&
            stat.date.month == today.month &&
            stat.date.day == today.day;
        if (!isToday && stat.wordcount > max) {
          max = stat.wordcount;
        }
      }
    }
    return max;
  }

  String _todayKey(DateTime today) =>
      '${today.year}-${today.month.toString().padLeft(2, '0')}-${today.day.toString().padLeft(2, '0')}';

  String _formatNumber(int n) => n.toString().replaceAllMapped(
    RegExp(r'(\d)(?=(\d{3})+(?!\d))'),
    (m) => '${m[1]},',
  );

  String _termMilestoneMessage(int milestone) {
    switch (milestone) {
      case 100:
        return '100 terms added today. Nice start!';
      case 250:
        return '250 terms today — you are on a roll!';
      case 500:
        return '500 terms today. Incredible!';
      case 1000:
        return '1000 terms today. Legendary!';
      default:
        return '${_formatNumber(milestone)} terms added today!';
    }
  }

  String _wordMilestoneMessage(int milestone) {
    switch (milestone) {
      case 1000:
        return '1,000 words read today!';
      case 5000:
        return '5,000 words today. Keep going!';
      case 10000:
        return '10,000 words today. Amazing!';
      default:
        return '${_formatNumber(milestone)} words read today!';
    }
  }
}
