import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:lute_for_mobile/features/settings/providers/settings_provider.dart';
import 'package:lute_for_mobile/shared/theme/theme_definitions.dart';
import 'package:lute_for_mobile/shared/theme/theme_presets.dart';

/// First-launch theme chooser shown before the server onboarding dialog.
///
/// Selecting an option applies it immediately so the user can preview
/// the theme behind the dialog. Tapping Continue dismisses the dialog
/// with the chosen [ThemeType].
class FirstLaunchThemeDialog extends ConsumerStatefulWidget {
  const FirstLaunchThemeDialog({super.key});

  @override
  ConsumerState<FirstLaunchThemeDialog> createState() =>
      _FirstLaunchThemeDialogState();
}

class _FirstLaunchThemeDialogState
    extends ConsumerState<FirstLaunchThemeDialog> {
  ThemeType? _selected;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final themeSettings = ref.watch(themeSettingsProvider);
    final selected = _selected ?? themeSettings.themeType;
    final maxHeight = MediaQuery.sizeOf(context).height * 0.82;

    return PopScope(
      canPop: false,
      child: Dialog(
        child: ConstrainedBox(
          constraints: BoxConstraints(maxWidth: 480, maxHeight: maxHeight),
          child: Padding(
            padding: const EdgeInsets.all(20),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Icon(
                      Icons.palette_outlined,
                      color: theme.colorScheme.primary,
                    ),
                    const SizedBox(width: 8),
                    const Expanded(
                      child: Text(
                        'Choose a theme',
                        style: TextStyle(
                          fontSize: 18,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                const Text(
                  'Pick how Lute looks. You can change this any time in '
                  'Settings.',
                ),
                const SizedBox(height: 16),
                Flexible(
                  child: SingleChildScrollView(
                    child: Column(
                      children: [
                        for (final themeType in ThemeType.values) ...[
                          _ThemeOptionCard(
                            themeType: themeType,
                            selected: themeType == selected,
                            onTap: () {
                              setState(() => _selected = themeType);
                              ref
                                  .read(themeSettingsProvider.notifier)
                                  .selectBuiltInTheme(themeType);
                            },
                          ),
                          if (themeType != ThemeType.values.last)
                            const SizedBox(height: 10),
                        ],
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 16),
                SizedBox(
                  width: double.infinity,
                  child: ElevatedButton(
                    onPressed: () async {
                      final choice = selected;
                      final navigator = Navigator.of(context);
                      await ref
                          .read(themeSettingsProvider.notifier)
                          .selectBuiltInTheme(choice);
                      if (!mounted) return;
                      navigator.pop(choice);
                    },
                    child: const Text('Continue'),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _ThemeOptionCard extends StatelessWidget {
  final ThemeType themeType;
  final bool selected;
  final VoidCallback onTap;

  const _ThemeOptionCard({
    required this.themeType,
    required this.selected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = switch (themeType) {
      ThemeType.light => lightThemePreset,
      ThemeType.dark => darkThemePreset,
      ThemeType.blackAndWhite => blackAndWhiteThemePreset,
      ThemeType.gruvboxDark => gruvboxDarkThemePreset,
      ThemeType.gruvboxLight => gruvboxLightThemePreset,
    };

    return Card(
      elevation: selected ? 4 : 1,
      margin: EdgeInsets.zero,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(10),
        side: BorderSide(
          color: selected
              ? theme.colorScheme.primary
              : theme.colorScheme.outlineVariant,
          width: selected ? 2 : 1,
        ),
      ),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(10),
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Row(
            children: [
              Container(
                width: 44,
                height: 44,
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(
                    color: scheme.border.outline.withValues(alpha: 0.4),
                  ),
                  gradient: LinearGradient(
                    colors: [
                      scheme.material3.primary,
                      scheme.material3.secondary,
                      scheme.background.background,
                    ],
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                  ),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      _themeLabel(themeType),
                      style: const TextStyle(fontWeight: FontWeight.w600),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      _themeDescription(themeType),
                      style: TextStyle(
                        fontSize: 12,
                        color: theme.colorScheme.onSurface.withValues(
                          alpha: 0.7,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              Icon(
                selected ? Icons.check_circle : Icons.circle_outlined,
                color: selected
                    ? theme.colorScheme.primary
                    : theme.colorScheme.onSurface.withValues(alpha: 0.5),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

String _themeLabel(ThemeType themeType) {
  switch (themeType) {
    case ThemeType.light:
      return 'Light';
    case ThemeType.dark:
      return 'Dark';
    case ThemeType.blackAndWhite:
      return 'Black and White device';
    case ThemeType.gruvboxDark:
      return 'Gruvbox Dark';
    case ThemeType.gruvboxLight:
      return 'Gruvbox Light';
  }
}

String _themeDescription(ThemeType themeType) {
  switch (themeType) {
    case ThemeType.light:
      return 'Bright, clean interface';
    case ThemeType.dark:
      return 'Dark interface for low light';
    case ThemeType.blackAndWhite:
      return 'Optimized for black and white screens';
    case ThemeType.gruvboxDark:
      return 'Retro groove dark palette';
    case ThemeType.gruvboxLight:
      return 'Retro groove light palette';
  }
}

/// Show the first-launch theme chooser and return the selected theme.
Future<ThemeType?> showFirstLaunchThemeDialog(BuildContext context) {
  return showDialog<ThemeType>(
    context: context,
    barrierDismissible: false,
    builder: (_) => const FirstLaunchThemeDialog(),
  );
}
