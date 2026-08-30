import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../app.dart';
import '../../../features/settings/providers/settings_provider.dart';
import '../../../shared/providers/language_data_provider.dart';
import '../../../shared/theme/theme_extensions.dart';
import '../providers/stats_provider.dart';
import '../providers/terms_added_today_provider.dart';

class TermsAddedTodayCard extends ConsumerStatefulWidget {
  const TermsAddedTodayCard({super.key});

  @override
  ConsumerState<TermsAddedTodayCard> createState() =>
      _TermsAddedTodayCardState();
}

class _TermsAddedTodayCardState extends ConsumerState<TermsAddedTodayCard> {
  bool _manualLoadRequested = false;
  bool _wasActive = false;
  int? _refreshedForLang;

  @override
  Widget build(BuildContext context) {
    final isStatsScreenActive =
        ref.watch(currentScreenRouteProvider) == 'stats';
    if (!isStatsScreenActive) {
      _wasActive = false;
      return const SizedBox.shrink();
    }

    final settings = ref.watch(settingsProvider);
    final statsState = ref.watch(statsProvider);
    final selectedLanguageName = statsState.value?.selectedLanguage?.language;
    final languageList = ref.watch(languageListProvider).value ?? const [];
    int? selectedLanguageId;
    if (selectedLanguageName != null) {
      for (final language in languageList) {
        if (language.name == selectedLanguageName) {
          selectedLanguageId = language.id;
          break;
        }
      }
    }

    // Force a fresh fetch whenever the stats screen is (re)opened or the
    // selected language changes, so the cached provider value doesn't go stale.
    if (!_wasActive || _refreshedForLang != selectedLanguageId) {
      _wasActive = true;
      _refreshedForLang = selectedLanguageId;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) {
          ref.invalidate(termsAddedTodayProvider(_refreshedForLang));
        }
      });
    }

    final shouldAutoLoad = settings.autoLoadTermStatsCards;
    final shouldLoad = shouldAutoLoad || _manualLoadRequested;

    if (!shouldLoad) {
      return _buildCollapsedCard(context, selectedLanguageId);
    }

    if (selectedLanguageName != null && selectedLanguageId == null) {
      return _buildLoadingCard(context);
    }

    final termsToday = ref.watch(termsAddedTodayProvider(selectedLanguageId));

    return termsToday.when(
      loading: () => _buildLoadingCard(context),
      error: (error, _) =>
          _buildErrorCard(context, error.toString(), selectedLanguageId),
      data: (stats) => _buildLoadedCard(context, stats),
    );
  }

  Widget _buildCollapsedCard(BuildContext context, int? selectedLanguageId) {
    return Card(
      margin: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Terms Added Today',
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                  const SizedBox(height: 4),
                  Text(
                    'Disabled automatic loading',
                    style: Theme.of(context).textTheme.bodySmall?.copyWith(
                      color: context.appColorScheme.text.secondary,
                    ),
                  ),
                ],
              ),
            ),
            TextButton(
              onPressed: () {
                ref.invalidate(termsAddedTodayProvider(selectedLanguageId));
                setState(() => _manualLoadRequested = true);
              },
              child: const Text('Load'),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildLoadingCard(BuildContext context) {
    return Card(
      margin: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Row(
          children: [
            Expanded(
              child: Text(
                'Terms Added Today',
                style: Theme.of(context).textTheme.titleMedium,
              ),
            ),
            const SizedBox(
              width: 20,
              height: 20,
              child: CircularProgressIndicator(strokeWidth: 2),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildErrorCard(
    BuildContext context,
    String error,
    int? selectedLanguageId,
  ) {
    return Card(
      margin: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Terms Added Today',
              style: Theme.of(context).textTheme.titleMedium,
            ),
            const SizedBox(height: 8),
            Text(
              error,
              style: Theme.of(
                context,
              ).textTheme.bodySmall?.copyWith(color: context.error),
            ),
            const SizedBox(height: 8),
            TextButton(
              onPressed: () {
                ref.invalidate(termsAddedTodayProvider(selectedLanguageId));
              },
              child: const Text('Retry'),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildLoadedCard(BuildContext context, TermsAddedToday stats) {
    return Card(
      margin: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Terms Added Today',
              style: Theme.of(context).textTheme.titleMedium,
            ),
            const SizedBox(height: 12),
            Text(
              stats.todayCount.toString(),
              style: Theme.of(
                context,
              ).textTheme.headlineMedium?.copyWith(fontWeight: FontWeight.bold),
            ),
            const SizedBox(height: 4),
            Text(
              'Record: ${stats.record}',
              style: Theme.of(context).textTheme.bodySmall?.copyWith(
                color: context.appColorScheme.text.secondary,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
