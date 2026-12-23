import 'package:flutter/material.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:lute_for_mobile/core/logger/api_logger.dart';
import 'package:lute_for_mobile/features/reader/widgets/reader_screen.dart';
import 'package:lute_for_mobile/features/reader/widgets/reader_drawer_settings.dart';
import 'package:lute_for_mobile/features/reader/widgets/sentence_reader_screen.dart';
import 'package:lute_for_mobile/features/reader/providers/audio_player_provider.dart';
import 'package:lute_for_mobile/features/reader/providers/current_book_provider.dart';

import 'package:lute_for_mobile/features/settings/widgets/settings_screen.dart';
import 'package:lute_for_mobile/features/settings/widgets/help_screen.dart';
import 'package:lute_for_mobile/features/books/widgets/books_screen.dart';
import 'package:lute_for_mobile/features/books/widgets/books_drawer_settings.dart';
import 'package:lute_for_mobile/features/terms/widgets/terms_screen.dart';
import 'package:lute_for_mobile/features/stats/widgets/stats_screen.dart';
import 'package:lute_for_mobile/shared/theme/app_theme.dart';
import 'package:lute_for_mobile/shared/theme/theme_definitions.dart';
import 'package:lute_for_mobile/features/settings/providers/settings_provider.dart';
import 'package:lute_for_mobile/features/settings/models/settings.dart';
import 'package:lute_for_mobile/shared/widgets/app_drawer.dart';
import 'package:lute_for_mobile/features/books/providers/books_provider.dart';
import 'package:lute_for_mobile/features/books/models/book.dart';
import 'package:lute_for_mobile/core/services/termux_service.dart';
import 'package:lute_for_mobile/core/services/embedded_server_service.dart';
import 'package:lute_for_mobile/core/services/backup_folder_service.dart';
import 'package:lute_for_mobile/shared/providers/app_startup_providers.dart';
import 'package:lute_for_mobile/shared/providers/network_providers.dart';
import 'package:lute_for_mobile/features/settings/widgets/onboarding_dialog.dart';
import 'package:lute_for_mobile/features/settings/widgets/first_launch_theme_dialog.dart';
import 'package:lute_for_mobile/features/settings/widgets/backup_location_prompt.dart';
import 'package:lute_for_mobile/features/settings/widgets/on_device_first_run_dialog.dart';

class RestartWidget extends StatefulWidget {
  final Widget child;

  const RestartWidget({super.key, required this.child});

  static void restartApp(BuildContext context) {
    context.findAncestorStateOfType<_RestartWidgetState>()?.restartApp();
  }

  @override
  State<RestartWidget> createState() => _RestartWidgetState();
}

class _RestartWidgetState extends State<RestartWidget> {
  Key _key = UniqueKey();

  void restartApp() {
    setState(() {
      _key = UniqueKey();
    });
  }

  @override
  Widget build(BuildContext context) {
    return KeyedSubtree(key: _key, child: widget.child);
  }
}

final navigationProvider = Provider<NavigationController>((ref) {
  return NavigationController();
});

class CurrentScreenRouteNotifier extends Notifier<String> {
  @override
  String build() {
    return 'reader';
  }

  void setRoute(String route) {
    state = route;
  }
}

final currentScreenRouteProvider =
    NotifierProvider<CurrentScreenRouteNotifier, String>(() {
      return CurrentScreenRouteNotifier();
    });

class NavigationController {
  NavigationController._internal();
  static final NavigationController _instance =
      NavigationController._internal();
  factory NavigationController() => _instance;

  final List<Function(int, int?)> _readerListeners = [];
  final List<Function(String)> _screenListeners = [];

  void addReaderListener(Function(int, int?) listener) {
    if (!_readerListeners.contains(listener)) {
      _readerListeners.add(listener);
    }
  }

  void removeReaderListener(Function(int, int?) listener) {
    _readerListeners.remove(listener);
  }

  void addScreenListener(Function(String) listener) {
    if (!_screenListeners.contains(listener)) {
      _screenListeners.add(listener);
    }
  }

  void removeScreenListener(Function(String) listener) {
    _screenListeners.remove(listener);
  }

  void navigateToReader(int bookId, [int? pageNum]) {
    ApiLogger.logRequest(
      'NavigationController.navigateToReader',
      details: 'bookId=$bookId, pageNum=$pageNum',
    );
    for (final listener in List<Function(int, int?)>.from(_readerListeners)) {
      try {
        listener(bookId, pageNum);
      } catch (e, stackTrace) {
        ApiLogger.logError(
          'navigateToReader.listener',
          e,
          stackTrace: stackTrace,
        );
      }
    }
    navigateToScreen('reader');
  }

  void navigateToScreen(String route) {
    for (final listener in List<Function(String)>.from(_screenListeners)) {
      try {
        listener(route);
      } catch (e, stackTrace) {
        ApiLogger.logError(
          'NavigationController.navigateToScreen.listener',
          e,
          stackTrace: stackTrace,
        );
      }
    }
  }
}

class App extends ConsumerWidget {
  const App({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final themeSettings = ref.watch(themeSettingsProvider);

    ThemeMode themeMode;
    switch (themeSettings.themeType) {
      case ThemeType.light:
        themeMode = ThemeMode.light;
        break;
      case ThemeType.dark:
        themeMode = ThemeMode.dark;
        break;
      case ThemeType.blackAndWhite:
        themeMode = ThemeMode.light;
        break;
      case ThemeType.gruvboxDark:
        themeMode = ThemeMode.dark;
        break;
      case ThemeType.gruvboxLight:
        themeMode = ThemeMode.light;
        break;
    }

    return RestartWidget(
      child: MaterialApp(
        title: 'LuteForMobile',
        debugShowCheckedModeBanner: false,
        theme: switch (themeSettings.themeType) {
          ThemeType.blackAndWhite => AppTheme.blackAndWhiteTheme(themeSettings),
          ThemeType.gruvboxLight => AppTheme.gruvboxLightTheme(themeSettings),
          _ => AppTheme.lightTheme(themeSettings),
        },
        darkTheme: switch (themeSettings.themeType) {
          ThemeType.gruvboxDark => AppTheme.gruvboxDarkTheme(themeSettings),
          _ => AppTheme.darkTheme(themeSettings),
        },
        themeMode: themeMode,
        home: const MainNavigation(),
      ),
    );
  }
}

class MainNavigation extends ConsumerStatefulWidget {
  const MainNavigation({super.key});

  @override
  ConsumerState<MainNavigation> createState() => _MainNavigationState();
}

class _MainNavigationState extends ConsumerState<MainNavigation> {
  int _currentIndex = 0;
  String _currentRoute = 'reader';
  final GlobalKey<ReaderScreenState> _readerKey =
      GlobalKey<ReaderScreenState>();
  final GlobalKey<State<StatefulWidget>> _booksKey =
      GlobalKey<State<StatefulWidget>>();
  final GlobalKey<State<StatefulWidget>> _statsKey =
      GlobalKey<State<StatefulWidget>>();
  final GlobalKey<SettingsScreenState> _settingsKey =
      GlobalKey<SettingsScreenState>();
  final GlobalKey<SentenceReaderScreenState> _sentenceReaderKey =
      GlobalKey<SentenceReaderScreenState>();
  final GlobalKey<ScaffoldState> _scaffoldKey = GlobalKey<ScaffoldState>();
  late final NavigationController _navigationController;
  final GlobalKey<State<StatefulWidget>> _termsKey =
      GlobalKey<State<StatefulWidget>>();
  final GlobalKey<State<StatefulWidget>> _helpKey =
      GlobalKey<State<StatefulWidget>>();
  bool _needsDataRefresh = false;

  @override
  void initState() {
    super.initState();
    _navigationController = ref.read(navigationProvider);

    WidgetsBinding.instance.addPostFrameCallback((_) {
      ref.read(currentScreenRouteProvider.notifier).setRoute('reader');
      _updateDrawerSettings();
      _checkAndStartLute3IfNeeded();
      _loadLastReadBook();
      _maybeShowOnboarding();
    });
    _navigationController.addReaderListener(_handleNavigateToReader);
    _navigationController.addScreenListener(_handleNavigateToScreen);
  }

  Future<void> _checkAndStartLute3IfNeeded() async {
    final settings = ref.read(settingsProvider);
    if (settings.serverUrl == Settings.termuxUrl) {
      for (int i = 0; i < 15; i++) {
        final isRunning = await TermuxService.isServerRunning(
          settings.serverUrl,
        );
        if (isRunning) {
          if (_needsDataRefresh) {
            _needsDataRefresh = false;
            ref.read(booksProvider.notifier).loadBooks(forceRefresh: true);
            _loadLastReadBook();
          }
          break;
        }
        await Future.delayed(const Duration(milliseconds: 500));
      }
    } else if (settings.localServerMode == LocalServerMode.onDevice) {
      // For the on-device server, main.dart already tried to start it.
      // If we got a URL, the embedded server is up; refresh data once.
      if (settings.serverUrl.isNotEmpty && _needsDataRefresh) {
        _needsDataRefresh = false;
        ref.read(booksProvider.notifier).loadBooks(forceRefresh: true);
        _loadLastReadBook();
      }
    }
  }

  @override
  void dispose() {
    _navigationController.removeReaderListener(_handleNavigateToReader);
    _navigationController.removeScreenListener(_handleNavigateToScreen);
    super.dispose();
  }

  /// First-launch onboarding: ask the user whether they want to
  /// connect to an existing server or use the integrated one. Runs
  /// once (see `onboarding_completed`).
  Future<void> _maybeShowOnboarding() async {
    try {
      final notifier = ref.read(settingsProvider.notifier);
      if (await notifier.onboardingCompleted()) return;
      if (!await notifier.isFreshInstall()) {
        // Existing user upgrading; don't force the first-launch flow.
        await notifier.markOnboardingCompleted();
        return;
      }
      // Let the app settle before presenting the dialogs.
      await Future.delayed(const Duration(milliseconds: 800));
      if (!mounted) return;

      // First launch: pick a theme before choosing how to connect.
      if (!await notifier.firstLaunchThemeCompleted()) {
        if (!mounted) return;
        final themeType = await showFirstLaunchThemeDialog(context);
        if (!mounted) return;
        if (themeType != null) {
          await ref
              .read(themeSettingsProvider.notifier)
              .selectBuiltInTheme(themeType);
          await notifier.markFirstLaunchThemeCompleted();
        }
        if (!mounted) return;
      }

      if (!mounted) return;
      final choice = await showOnboardingDialog(context);
      await notifier.markOnboardingCompleted();
      if (!mounted) return;
      switch (choice) {
        case OnboardingChoice.existing:
          await _handleExistingServerChoice();
        case OnboardingChoice.integrated:
          await _handleIntegratedChoice();
        case null:
          // Dismissed; stay on the default (remote) mode.
          break;
      }
    } catch (e, st) {
      ApiLogger.logError('_maybeShowOnboarding', e, stackTrace: st);
    }
  }

  Future<void> _handleExistingServerChoice() async {
    await ref
        .read(settingsProvider.notifier)
        .setLocalServerMode(LocalServerMode.remote);
    _handleNavigateToScreen('settings');
    await Future.delayed(const Duration(milliseconds: 150));
    _settingsKey.currentState?.focusLocalUrlField();
  }

  Future<void> _handleIntegratedChoice() async {
    final notifier = ref.read(settingsProvider.notifier);
    await notifier.setLocalServerMode(LocalServerMode.onDevice);

    String url = '';
    try {
      url = await EmbeddedServerService.instance.start();
    } catch (e) {
      ApiLogger.logError('onboarding integrated server start', e);
    }
    if (url.isNotEmpty) {
      await notifier.setOnDeviceServerUrl(url);
    }
    if (!mounted) return;

    if (url.isEmpty) {
      // Server failed to start; land on the on-device section, which
      // shows the error and recovery options.
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('The on-device server failed to start.'),
        ),
      );
      _handleNavigateToScreen('settings');
      return;
    }

    // Restore-from-backup / start-fresh chooser for the fresh DB.
    await showOnDeviceFirstRunDialog(context);
    if (!mounted) return;

    // Ask for a durable backup location (skip if already configured).
    final configured = await BackupFolderService.instance.isConfigured();
    if (!configured) {
      await showBackupLocationPrompt(context);
    }
  }

  void _handleNavigateToReader(int bookId, [int? pageNum]) {
    final booksState = ref.read(booksProvider);
    final allBooks = [...booksState.activeBooks, ...booksState.archivedBooks];
    final book = allBooks.firstWhere(
      (b) => b.id == bookId,
      orElse: () => Book(
        id: bookId,
        title: '',
        language: '',
        langId: 0,
        totalPages: 0,
        currentPage: 0,
        percent: 0,
        wordCount: 0,
        distinctTerms: null,
        unknownPct: null,
        statusDistribution: null,
        lastStatsRefresh: null,
      ),
    );

    ref
        .read(settingsProvider.notifier)
        .updateCurrentBook(bookId, pageNum, book.langId);

    ref.read(currentBookProvider.notifier).setBook(book);
    ref.read(booksProvider.notifier).setCurrentBook(bookId);

    setState(() {
      _currentIndex = 0;
    });

    if (_readerKey.currentState != null) {
      _readerKey.currentState!.loadBook(bookId, pageNum);
    } else {
      ApiLogger.logError(
        '_handleNavigateToReader',
        Exception('Reader not ready'),
      );
    }
    _updateDrawerSettings();
  }

  void _handleNavigateToScreen(String route) {
    final routeToIndex = {
      'reader': 0,
      'books': 1,
      'terms': 2,
      'stats': 3,
      'help': 4,
      'settings': 5,
      'sentence-reader': 6,
    };

    if (_currentRoute == 'reader' && route != 'reader') {
      ref.read(audioPlayerProvider.notifier).reset();
    }
    _currentRoute = route;

    final index = routeToIndex[route] ?? 0;
    setState(() {
      _currentIndex = index;
    });

    if (route == 'books') {
      ref.read(booksProvider.notifier).loadBooks();
    }

    ref.read(currentScreenRouteProvider.notifier).setRoute(route);
    _updateDrawerSettings();
  }

  void _loadLastReadBook() async {
    final settings = ref.read(settingsProvider);
    if (settings.currentBookId == null) return;

    if (_readerKey.currentState != null) {
      await _readerKey.currentState!.loadBook(settings.currentBookId!);
    }
  }

  void _updateDrawerSettings() {
    final currentRoute = ref.read(currentScreenRouteProvider);
    switch (currentRoute) {
      case 'reader':
      case 'settings':
      case 'sentence-reader':
        ref
            .read(currentViewDrawerSettingsProvider.notifier)
            .updateSettings(ReaderDrawerSettings(currentRoute: currentRoute));
        break;
      case 'books':
        ref
            .read(currentViewDrawerSettingsProvider.notifier)
            .updateSettings(const BooksDrawerSettings());
        break;
      case 'terms':
      case 'stats':
      case 'help':
        ref
            .read(currentViewDrawerSettingsProvider.notifier)
            .updateSettings(null);
        break;
      default:
        ref
            .read(currentViewDrawerSettingsProvider.notifier)
            .updateSettings(null);
    }
  }

  bool _autoBackupTriggered = false;

  void _triggerAutoBackup() {
    final settings = ref.read(settingsProvider);
    if (settings.serverUrl.isNotEmpty && !_autoBackupTriggered) {
      _autoBackupTriggered = true;
      ref.read(apiServiceProvider).triggerAutoBackup();
    }
  }

  @override
  Widget build(BuildContext context) {
    // Trigger auto backup if books already loaded, otherwise listen for it
    final booksLoaded = ref.read(booksLoadingCompleteProvider);
    if (booksLoaded) {
      _triggerAutoBackup();
    }

    // Listen for books loading completion and trigger auto backup
    ref.listen(booksLoadingCompleteProvider, (previous, next) {
      if (next == true && previous != true) {
        _triggerAutoBackup();
      }
    });

    // Also listen for settings to load and trigger backup
    ref.listen(settingsProvider, (previous, next) {
      if (previous?.serverUrl.isEmpty == true && next.serverUrl.isNotEmpty) {
        _triggerAutoBackup();
      }
    });

    return Scaffold(
      key: _scaffoldKey,
      drawer: AppDrawer(
        currentRoute: ref.watch(currentScreenRouteProvider),
        onNavigate: (route) async {
          _handleNavigateToScreen(route);
          if (route == 'reader' && _readerKey.currentState != null) {
            _readerKey.currentState!.reloadPage();
          }
        },
      ),
      body: _currentIndex == 4
          ? HelpScreen(key: _helpKey, scaffoldKey: _scaffoldKey)
          : _currentIndex == 6
          ? SentenceReaderScreen(
              key: _sentenceReaderKey,
              scaffoldKey: _scaffoldKey,
            )
          : IndexedStack(
              index: _currentIndex > 4 ? _currentIndex - 1 : _currentIndex,
              children: [
                Consumer(
                  builder: (context, ref, child) =>
                      ReaderScreen(key: _readerKey, scaffoldKey: _scaffoldKey),
                ),
                Consumer(
                  builder: (context, ref, child) =>
                      BooksScreen(key: _booksKey, scaffoldKey: _scaffoldKey),
                ),
                Consumer(
                  builder: (context, ref, child) =>
                      TermsScreen(key: _termsKey, scaffoldKey: _scaffoldKey),
                ),
                Consumer(
                  builder: (context, ref, child) =>
                      StatsScreen(key: _statsKey, scaffoldKey: _scaffoldKey),
                ),
                Consumer(
                  builder: (context, ref, child) => SettingsScreen(
                    key: _settingsKey,
                    scaffoldKey: _scaffoldKey,
                  ),
                ),
              ],
            ),
    );
  }
}
