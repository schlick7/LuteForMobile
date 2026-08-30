import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../shared/providers/network_providers.dart';

/// Terms added today (and the best single-day record), for a given language
/// (null = all languages). Shared between the stats "Terms Added Today" card
/// and the reader's motivational banners so the expensive term-history fetch
/// runs only once per language and is reused everywhere.
class TermsAddedToday {
  final int todayCount;
  final int record;
  final bool newRecord;

  const TermsAddedToday({
    required this.todayCount,
    required this.record,
    required this.newRecord,
  });

  const TermsAddedToday.empty()
    : this(todayCount: 0, record: 0, newRecord: false);
}

class TermsAddedTodayNotifier extends AsyncNotifier<TermsAddedToday> {
  TermsAddedTodayNotifier(this.langId);

  final int? langId;

  @override
  Future<TermsAddedToday> build() => _compute(langId);

  Future<TermsAddedToday> _compute(int? langId) async {
    final apiService = ref.read(apiServiceProvider);
    final dailyCounts = <DateTime, int>{};
    final today = DateTime.now();
    final todayDate = DateTime(today.year, today.month, today.day);
    int start = 0;
    const batchSize = 1000;
    int recordsTotal = 0;
    bool hasMore = true;

    while (hasMore) {
      final response = await apiService.fetchAllTerms(
        start: start,
        length: batchSize,
        langId: langId,
      );
      final jsonString = response.data ?? '{}';
      final json = jsonDecode(jsonString) as Map<String, dynamic>;
      final data = (json['data'] as List?) ?? const [];
      recordsTotal = json['recordsTotal'] as int? ?? 0;

      for (final item in data) {
        final row = item as Map<String, dynamic>;
        final statusId = row['StID'] as int? ?? 0;
        if (!_isTrackedStatus(statusId)) continue;

        final createdAt = row['WoCreated'] as String? ?? '';
        if (createdAt.isEmpty) continue;
        final parsed = DateTime.tryParse(createdAt);
        if (parsed == null) continue;

        final date = DateTime(parsed.year, parsed.month, parsed.day);
        dailyCounts.update(date, (value) => value + 1, ifAbsent: () => 1);
      }

      start += data.length;
      hasMore = data.isNotEmpty && start < recordsTotal;
    }

    final todayCount = dailyCounts[todayDate] ?? 0;
    var previousBest = 0;
    dailyCounts.forEach((date, count) {
      if (date != todayDate && count > previousBest) {
        previousBest = count;
      }
    });
    final record = todayCount > previousBest ? todayCount : previousBest;

    return TermsAddedToday(
      todayCount: todayCount,
      record: record,
      newRecord: todayCount > previousBest,
    );
  }

  bool _isTrackedStatus(int statusId) {
    return (statusId >= 1 && statusId <= 5) || statusId == 99;
  }
}

final termsAddedTodayProvider =
    AsyncNotifierProvider.family<
      TermsAddedTodayNotifier,
      TermsAddedToday,
      int?
    >(TermsAddedTodayNotifier.new);
