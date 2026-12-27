import 'dart:async';
import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:lute_for_mobile/core/services/backup_service.dart';
import 'package:lute_for_mobile/shared/providers/server_status_provider.dart';
import 'queued_dio_interceptor.dart';
import 'api_request_queue.dart';

class ApiService {
  final Dio _dio;
  static bool enableLogging = kDebugMode;
  static final ApiRequestQueue _requestQueue = ApiRequestQueue();
  static const String _defaultTermImageSearchParams =
      'q=[LUTE]&form=HDRSC2&first=1&tsc=ImageHoverTitle';

  /// Generous defaults for slow devices / large databases.
  static const Duration defaultConnectTimeout = Duration(seconds: 30);
  static const Duration defaultReceiveTimeout = Duration(seconds: 60);
  static const Duration defaultSendTimeout = Duration(seconds: 30);

  /// Book list/stats endpoints can scan very large tables on e-ink
  /// tablets and other slow devices.
  static const Duration bookLoadTimeout = Duration(minutes: 2);

  ApiService({required String baseUrl, Dio? dio})
    : _dio =
          dio ??
          Dio(
            BaseOptions(
              baseUrl: baseUrl,
              connectTimeout: defaultConnectTimeout,
              receiveTimeout: defaultReceiveTimeout,
              sendTimeout: defaultSendTimeout,
              headers: {'Content-Type': 'text/html'},
              followRedirects: false,
              validateStatus: (status) => status != null && status < 400,
            ),
          ) {
    _requestQueue.initialize(baseUrl, _dio);
    _dio.interceptors.add(QueuedDioInterceptor(_requestQueue));
    _addRetryInterceptor();
    _addLoggingInterceptor();
    _addStatusInterceptor();
  }

  void _addStatusInterceptor() {
    _dio.interceptors.add(
      InterceptorsWrapper(
        onResponse: (response, handler) {
          ServerStatusManager.markSuccess();
          return handler.next(response);
        },
        onError: (error, handler) {
          ServerStatusManager.markError();
          return handler.next(error);
        },
      ),
    );
  }

  void _addRetryInterceptor() {
    _dio.interceptors.add(
      InterceptorsWrapper(
        onError: (error, handler) async {
          if (_shouldRetry(error)) {
            final retryCount = error.requestOptions.extra['retryCount'] ?? 0;
            if (retryCount < 1) {
              error.requestOptions.extra['retryCount'] = retryCount + 1;
              await Future.delayed(Duration(milliseconds: 200));
              try {
                final response = await _dio.fetch(error.requestOptions);
                return handler.resolve(response);
              } catch (e) {
                return handler.next(error);
              }
            }
          }
          return handler.next(error);
        },
      ),
    );
  }

  void _addLoggingInterceptor() {
    _dio.interceptors.add(
      InterceptorsWrapper(
        onRequest: (options, handler) {
          if (enableLogging) {
            print('API REQUEST: ${options.method} ${options.uri}');
            if (options.data != null) {
              print('  Data: ${options.data}');
            }
          }
          return handler.next(options);
        },
        onResponse: (response, handler) {
          if (enableLogging) {
            print(
              'API RESPONSE: ${response.requestOptions.method} ${response.requestOptions.uri} - ${response.statusCode}',
            );
          }
          return handler.next(response);
        },
        onError: (error, handler) {
          if (enableLogging) {
            print(
              'API ERROR: ${error.requestOptions.method} ${error.requestOptions.uri} - ${error.type}',
            );
          }
          return handler.next(error);
        },
      ),
    );
  }

  bool _shouldRetry(DioException error) {
    if (error.requestOptions.extra['noRetry'] == true) {
      return false;
    }
    if (error.type == DioExceptionType.connectionError) {
      return true;
    }
    if (error.type == DioExceptionType.connectionTimeout) {
      return true;
    }
    if (error.type == DioExceptionType.sendTimeout) {
      return true;
    }
    if (error.type == DioExceptionType.unknown &&
        error.error?.toString().contains('errno=103') == true) {
      return true;
    }
    if (error.type == DioExceptionType.unknown &&
        error.error?.toString().contains('Connection reset') == true) {
      return true;
    }
    if (error.type == DioExceptionType.unknown &&
        error.error?.toString().contains('Software caused connection abort') ==
            true) {
      return true;
    }
    if (error.type == DioExceptionType.receiveTimeout) {
      return true;
    }
    if (error.type == DioExceptionType.cancel) {
      return true;
    }
    return false;
  }

  bool get isConfigured => _dio.options.baseUrl.isNotEmpty;

  String get baseUrl => _dio.options.baseUrl;

  /// Loads a book page for active reading session.
  ///
  /// This method fetches the HTML content for a specific page and starts
  /// tracking the reading session by setting a start date. Use this when
  /// the user begins reading a new page or navigates to another page.
  ///
  /// Parameters:
  /// - [bookId]: The ID of the book to read from
  /// - [pageNum]: The page number to load
  ///
  /// Returns: HTML response containing the parsed page content with
  /// reading session tracking initialized
  ///
  /// See also:
  /// - [getBookPageStructure] - to get full HTML page with metadata
  /// - [peekBookPage] - to view a page without tracking
  /// - [refreshBookPage] - to reload current page without changing start date
  Future<Response<String>> loadBookPageForReading(
    int bookId,
    int pageNum,
  ) async {
    return await _dio.get<String>('/read/start_reading/$bookId/$pageNum');
  }

  Future<Response<String>> peekBookPage(int bookId, int pageNum) async {
    return await _dio.get<String>('/read/$bookId/peek/$pageNum');
  }

  Future<Response<String>> refreshBookPage(int bookId, int pageNum) async {
    return await _dio.get<String>('/read/refresh_page/$bookId/$pageNum');
  }

  Future<Response<String>> postPageDone(
    int bookId,
    int pageNum,
    bool restKnown,
  ) async {
    return await _dio.post<String>(
      '/read/page_done',
      data: {
        'bookid': bookId,
        'pagenum': pageNum,
        'restknown': restKnown ? 1 : 0,
      },
      options: Options(contentType: 'application/json'),
    );
  }

  Future<Response<String>> markPageRead(int bookId, int pageNum) async {
    return await postPageDone(bookId, pageNum, false);
  }

  Future<Response<String>> markPageKnown(int bookId, int pageNum) async {
    return await postPageDone(bookId, pageNum, true);
  }

  Future<Response<String>> getTermTooltip(int termId) async {
    final url = '/read/termpopup/$termId';
    return await _dio.get<String>(url);
  }

  Future<String> getRawTermTooltipHtml(int termId) async {
    final url = '/read/termpopup/$termId';
    final response = await _dio.get<String>(url);
    return response.data ?? '';
  }

  Future<Response<String>> getTermForm(int langId, String text) async {
    final encodedText = Uri.encodeComponent(text);
    return await _dio.get<String>('/read/termform/$langId/$encodedText');
  }

  Future<Response<String>> getTermFormById(int termId) async {
    return await _dio.get<String>('/read/edit_term/$termId');
  }

  Future<Response<String>> postTermForm(
    int langId,
    String text,
    dynamic data,
  ) async {
    final encodedText = Uri.encodeComponent(text);
    return await _dio.post<String>(
      '/read/termform/$langId/$encodedText',
      data: data,
      options: Options(contentType: Headers.formUrlEncodedContentType),
    );
  }

  Future<Response<String>> editTerm(int termId, dynamic data) async {
    return await _dio.post<String>(
      '/read/edit_term/$termId',
      data: data,
      options: Options(contentType: Headers.formUrlEncodedContentType),
    );
  }

  Future<Response<String>> saveTermImageFromUrl(
    int langId,
    String text,
    String src,
  ) async {
    return await _dio.post<String>(
      '/bing/save',
      data: {'src': src, 'text': text, 'langid': langId.toString()},
      options: Options(contentType: Headers.formUrlEncodedContentType),
    );
  }

  Future<Response<String>> uploadTermImage(
    int langId,
    String text,
    String imagePath,
  ) async {
    final payload = FormData.fromMap({
      'text': text,
      'langid': langId.toString(),
      'manual_image_file': await MultipartFile.fromFile(
        imagePath,
        filename: _filenameFromPath(imagePath),
      ),
    });
    return await _dio.post<String>('/bing/manual_image_post', data: payload);
  }

  Future<Response<String>> searchTermImages(
    int langId,
    String text,
    String searchString,
  ) async {
    final encodedText = Uri.encodeComponent(text);
    final encodedSearch = Uri.encodeComponent(
      _normalizeTermImageSearchString(searchString),
    );
    return await _dio.get<String>(
      '/bing/search/$langId/$encodedText/$encodedSearch',
    );
  }

  Future<Response<String>> getTermImageSearchPage(
    int langId,
    String text,
    String searchString,
  ) async {
    final encodedText = Uri.encodeComponent(text);
    final encodedSearch = Uri.encodeComponent(
      _normalizeTermImageSearchString(searchString),
    );
    return await _dio.get<String>(
      '/bing/search_page/$langId/$encodedText/$encodedSearch',
    );
  }

  String _normalizeTermImageSearchString(String searchString) {
    final trimmed = searchString.trim();
    if (trimmed.isEmpty) {
      return _defaultTermImageSearchParams;
    }

    // The server expects a Bing query-string template, not the raw term.
    if (trimmed.contains('[LUTE]') ||
        trimmed.contains('###') ||
        trimmed.contains('q=')) {
      return trimmed;
    }

    return _defaultTermImageSearchParams;
  }

  Future<Response<String>> getRawPath(String path) async {
    return await _dio.get<String>(path);
  }

  Future<Response<String>> getActiveBooks({
    int draw = 1,
    int start = 0,
    int length = 100,
    String? search,
  }) async {
    final data = {
      'draw': draw,
      'start': start,
      'length': length,
      'columns[0][data]': '0',
      'columns[0][name]': 'BkTitle',
      'columns[0][searchable]': 'true',
      'columns[0][orderable]': 'true',
      'columns[0][search][value]': '',
      'columns[0][search][regex]': 'false',
      'columns[1][data]': '1',
      'columns[1][name]': 'LgName',
      'columns[1][searchable]': 'true',
      'columns[1][orderable]': 'true',
      'columns[1][search][value]': '',
      'columns[1][search][regex]': 'false',
      'columns[2][data]': '2',
      'columns[2][name]': 'TagList',
      'columns[2][searchable]': 'true',
      'columns[2][orderable]': 'true',
      'columns[2][search][value]': '',
      'columns[2][search][regex]': 'false',
      'columns[3][data]': '3',
      'columns[3][name]': 'WordCount',
      'columns[3][searchable]': 'true',
      'columns[3][orderable]': 'true',
      'columns[3][search][value]': '',
      'columns[3][search][regex]': 'false',
      'columns[4][data]': '4',
      'columns[4][name]': 'UnknownPercent',
      'columns[4][searchable]': 'false',
      'columns[4][orderable]': 'true',
      'columns[4][search][value]': '',
      'columns[4][search][regex]': 'false',
      'columns[5][data]': '5',
      'columns[5][name]': 'LastOpenedDate',
      'columns[5][searchable]': 'false',
      'columns[5][orderable]': 'true',
      'columns[5][search][value]': '',
      'columns[5][search][regex]': 'false',
      'columns[6][data]': '6',
      'columns[6][name]': 'DistinctCount',
      'columns[6][searchable]': 'false',
      'columns[6][orderable]': 'true',
      'columns[6][search][value]': '',
      'columns[6][search][regex]': 'false',
      'columns[7][data]': '7',
      'columns[7][name]': 'StatusDistribution',
      'columns[7][searchable]': 'false',
      'columns[7][orderable]': 'false',
      'columns[7][search][value]': '',
      'columns[7][search][regex]': 'false',
      'search[value]': search ?? '',
      'search[regex]': 'false',
    };

    final response = await _dio.post<String>(
      '/book/datatables/active',
      data: data,
      options: Options(
        contentType: Headers.formUrlEncodedContentType,
        receiveTimeout: bookLoadTimeout,
      ),
    );
    return response;
  }

  Future<Response<String>> getArchivedBooks({
    int draw = 1,
    int start = 0,
    int length = 100,
    String? search,
  }) async {
    final data = {
      'draw': draw,
      'start': start,
      'length': length,
      'columns[0][data]': '0',
      'columns[0][name]': 'BkTitle',
      'columns[0][searchable]': 'true',
      'columns[0][orderable]': 'true',
      'columns[0][search][value]': '',
      'columns[0][search][regex]': 'false',
      'columns[1][data]': '1',
      'columns[1][name]': 'LgName',
      'columns[1][searchable]': 'true',
      'columns[1][orderable]': 'true',
      'columns[1][search][value]': '',
      'columns[1][search][regex]': 'false',
      'columns[2][data]': '2',
      'columns[2][name]': 'TagList',
      'columns[2][searchable]': 'true',
      'columns[2][orderable]': 'true',
      'columns[2][search][value]': '',
      'columns[2][search][regex]': 'false',
      'columns[3][data]': '3',
      'columns[3][name]': 'WordCount',
      'columns[3][searchable]': 'true',
      'columns[3][orderable]': 'true',
      'columns[3][search][value]': '',
      'columns[3][search][regex]': 'false',
      'columns[4][data]': '4',
      'columns[4][name]': 'UnknownPercent',
      'columns[4][searchable]': 'false',
      'columns[4][orderable]': 'true',
      'columns[4][search][value]': '',
      'columns[4][search][regex]': 'false',
      'columns[5][data]': '5',
      'columns[5][name]': 'LastOpenedDate',
      'columns[5][searchable]': 'false',
      'columns[5][orderable]': 'true',
      'columns[5][search][value]': '',
      'columns[5][search][regex]': 'false',
      'columns[6][data]': '6',
      'columns[6][name]': 'DistinctCount',
      'columns[6][searchable]': 'false',
      'columns[6][orderable]': 'true',
      'columns[6][search][value]': '',
      'columns[6][search][regex]': 'false',
      'columns[7][data]': '7',
      'columns[7][name]': 'StatusDistribution',
      'columns[7][searchable]': 'false',
      'columns[7][orderable]': 'false',
      'columns[7][search][value]': '',
      'columns[7][search][regex]': 'false',
      'search[value]': search ?? '',
      'search[regex]': 'false',
    };

    final response = await _dio.post<String>(
      '/book/datatables/archived',
      data: data,
      options: Options(
        contentType: Headers.formUrlEncodedContentType,
        receiveTimeout: bookLoadTimeout,
      ),
    );
    return response;
  }

  Future<Response<String>> getBookStats(
    int bookId, {
    Duration? timeout,
    bool forceRecalc = false,
    bool fullBook = false,
  }) async {
    final queryParameters = <String, dynamic>{};
    if (forceRecalc) {
      queryParameters['force_recalc'] = 'true';
    }
    if (fullBook) {
      queryParameters['full_book'] = 'true';
    }

    return await _dio.get<String>(
      '/book/table_stats/$bookId',
      queryParameters: queryParameters.isEmpty ? null : queryParameters,
      options: Options(
        connectTimeout: timeout,
        receiveTimeout: timeout ?? bookLoadTimeout,
        sendTimeout: timeout,
        extra: {'noRetry': true},
      ),
    );
  }

  /// Gets full HTML page structure for a book page.
  ///
  /// This method fetches the complete HTML page including metadata
  /// like title, page count, audio settings, and navigation elements.
  /// The text content placeholder (`<div id="thetext">`) will be empty.
  ///
  /// Use this to extract metadata (title, page count, audio info).
  /// Use [loadBookPageForReading] to get actual parsed text content.
  ///
  /// Parameters:
  /// - [bookId]: The ID of the book
  /// - [pageNum]: The page number (or leave out to get current page)
  ///
  /// Returns: Full HTML page structure with metadata elements
  ///
  /// See also:
  /// - [loadBookPageForReading] - to get actual page text content
  Future<Response<String>> getBookPageStructure(
    int bookId, [
    int? pageNum,
  ]) async {
    final path = pageNum != null
        ? '/read/$bookId/page/$pageNum'
        : '/read/$bookId';
    return await _dio.get<String>(path);
  }

  Future<Response<String>> searchTerms(String text, int langId) async {
    final encodedText = Uri.encodeComponent(text);
    return await _dio.get<String>('/term/search/$encodedText/$langId');
  }

  Future<Response<String>> createTerm(int langId, String term) async {
    final encodedTerm = Uri.encodeComponent(term);
    return await _dio.post<String>(
      '/read/termform/$langId/$encodedTerm',
      data: {'text': term},
      options: Options(contentType: Headers.formUrlEncodedContentType),
    );
  }

  Future<Response<String>> getLanguageSettings(int langId) async {
    return await _dio.get<String>('/language/edit/$langId');
  }

  Future<Response<String>> postLanguageSettings(
    int langId,
    dynamic data,
  ) async {
    return await _dio.post<String>(
      '/language/edit/$langId',
      data: data,
      options: Options(contentType: Headers.formUrlEncodedContentType),
    );
  }

  Future<Response<String>> getLanguages() async {
    return await _dio.get<String>(
      '/language/index',
      options: Options(receiveTimeout: bookLoadTimeout),
    );
  }

  Future<Response<String>> getNewLanguageSettings({
    String? templateName,
  }) async {
    if (templateName != null && templateName.trim().isNotEmpty) {
      final encodedTemplate = Uri.encodeComponent(templateName.trim());
      return await _dio.get<String>('/language/new/$encodedTemplate');
    }
    return await _dio.get<String>('/language/new');
  }

  Future<Response<String>> postNewLanguageSettings(
    dynamic data, {
    String? templateName,
  }) async {
    final path = (templateName != null && templateName.trim().isNotEmpty)
        ? '/language/new/${Uri.encodeComponent(templateName.trim())}'
        : '/language/new';
    return await _dio.post<String>(
      path,
      data: data,
      options: Options(contentType: Headers.formUrlEncodedContentType),
    );
  }

  Future<Response<String>> loadPredefinedLanguage(String languageName) async {
    final encodedName = Uri.encodeComponent(languageName.trim());
    return await _dio.get<String>('/language/load_predefined/$encodedName');
  }

  Future<Response<String>> deleteLanguage(int langId) async {
    return await _dio.post<String>('/language/delete/$langId');
  }

  Future<Response<String>> getBookNew({String? importUrl}) async {
    if (importUrl != null && importUrl.trim().isNotEmpty) {
      return await _dio.get<String>(
        '/book/new',
        queryParameters: {'importurl': importUrl.trim()},
      );
    }
    return await _dio.get<String>('/book/new');
  }

  Future<Response<String>> createBook(dynamic data) async {
    if (data is FormData) {
      return await _dio.post<String>('/book/new', data: data);
    }

    return await _dio.post<String>(
      '/book/new',
      data: data,
      options: Options(contentType: Headers.formUrlEncodedContentType),
    );
  }

  Future<void> invalidateAllBookStatsCache({Duration? timeout}) async {
    await _dio.get<String>(
      '/refresh_all_stats',
      options: Options(
        receiveTimeout: timeout ?? bookLoadTimeout,
        sendTimeout: timeout,
      ),
    );
  }

  Future<Response<String>> getSettingsPage() async {
    return await _dio.get<String>('/settings/index');
  }

  Future<Response<String>> setUserSetting(String key, String value) async {
    return await _dio.post<String>('/settings/set/$key/$value');
  }

  Future<Response<String>> archiveBook(int bookId) async {
    return await _dio.post<String>('/book/archive/$bookId');
  }

  Future<Response<String>> unarchiveBook(int bookId) async {
    return await _dio.post<String>('/book/unarchive/$bookId');
  }

  Future<Response<String>> deleteBook(int bookId) async {
    return await _dio.post<String>('/book/delete/$bookId');
  }

  Future<Response<String>> getBookEdit(int bookId) async {
    return await _dio.get<String>('/book/edit/$bookId');
  }

  Future<Response<String>> postBookEdit(int bookId, dynamic data) async {
    if (data is FormData) {
      return await _dio.post<String>('/book/edit/$bookId', data: data);
    }
    return await _dio.post<String>(
      '/book/edit/$bookId',
      data: data,
      options: Options(contentType: Headers.formUrlEncodedContentType),
    );
  }

  Future<Response<String>> postPlayerData(
    int bookId,
    double position,
    List<double> bookmarks,
  ) async {
    final bookmarksString = bookmarks.map((b) => b.toString()).join(';');
    return await _dio.post<String>(
      '/read/save_player_data',
      data: {
        'bookid': bookId,
        'position': position,
        'bookmarks': bookmarksString,
      },
      options: Options(contentType: 'application/json'),
    );
  }

  String _filenameFromPath(String path) {
    final normalized = path.replaceAll('\\', '/');
    final segments = normalized.split('/');
    if (segments.isEmpty) return path;
    return segments.last;
  }

  Future<Response<String>> getTermsDatatables({
    required int draw,
    required int start,
    required int length,
    String? search,
    int? langId,
    int? status,
    Set<String>? selectedStatuses,
  }) async {
    final data = {
      'draw': draw,
      'start': start,
      'length': length,
      'columns[0][data]': '0',
      'columns[0][name]': 'WoText',
      'columns[0][searchable]': 'true',
      'columns[0][orderable]': 'true',
      'columns[0][search][value]': '',
      'columns[0][search][regex]': 'false',
      'columns[1][data]': '1',
      'columns[1][name]': 'WoTranslation',
      'columns[1][searchable]': 'true',
      'columns[1][orderable]': 'true',
      'columns[2][data]': '2',
      'columns[2][name]': 'StID',
      'columns[2][searchable]': 'true',
      'columns[2][orderable]': 'true',
      'search[value]': search ?? '',
      'search[regex]': 'false',
      'filtAgeMin': '0',
      'filtAgeMax': '',
      'filtStatusMin': '0',
      'filtStatusMax': '99',
      'filtLanguage': langId?.toString() ?? '0',
      'filtText': search ?? '',
      'filtTermIDs': '',
      'parentags': '',
      'included_parentags': '',
      'excluded_parentags': '',
    };

    if (selectedStatuses != null && selectedStatuses.isNotEmpty) {
      final statusInts = selectedStatuses
          .map((s) => int.tryParse(s))
          .whereType<int>()
          .toList();

      if (statusInts.isNotEmpty) {
        data['filtStatusMin'] = statusInts
            .reduce((a, b) => a < b ? a : b)
            .toString();
        data['filtStatusMax'] = statusInts
            .reduce((a, b) => a > b ? a : b)
            .toString();
      }

      if (statusInts.contains(98)) {
        data['filtIncludeIgnored'] = 'true';
      }
    }

    return await _dio.post<String>(
      '/term/datatables',
      data: data,
      options: Options(contentType: Headers.formUrlEncodedContentType),
    );
  }

  Future<Response<String>> deleteTerm(int termId) async {
    return await _dio.post<String>('/term/delete/$termId');
  }

  Future<Response<String>> getTermCounts({
    required int? langId,
    int? statusMin,
    int? statusMax,
    String? search,
    int? ageMin,
    int? ageMax,
    Duration? timeout,
  }) async {
    final data = {
      'draw': 1,
      'start': 0,
      'length': 0,
      'columns[0][data]': '0',
      'columns[0][name]': 'WoText',
      'columns[0][searchable]': 'true',
      'columns[0][orderable]': 'true',
      'columns[1][data]': '1',
      'columns[1][name]': 'WoTranslation',
      'columns[1][searchable]': 'true',
      'columns[1][orderable]': 'true',
      'columns[2][data]': '2',
      'columns[2][name]': 'StID',
      'columns[2][searchable]': 'true',
      'columns[2][orderable]': 'true',
      'search[value]': search ?? '',
      'search[regex]': 'false',
      'filtAgeMin': (ageMin ?? 0).toString(),
      'filtAgeMax': ageMax?.toString() ?? '',
      'filtStatusMin': (statusMin ?? 0).toString(),
      'filtStatusMax': (statusMax ?? 99).toString(),
      'filtLanguage': langId?.toString() ?? '0',
      'filtText': search ?? '',
      'filtTermIDs': '',
      'parentags': '',
      'included_parentags': '',
      'excluded_parentags': '',
    };

    return await _dio.post<String>(
      '/term/datatables',
      data: data,
      options: Options(
        contentType: Headers.formUrlEncodedContentType,
        sendTimeout: timeout,
        receiveTimeout: timeout,
      ),
    );
  }

  Future<Response<String>> getStatsData() async {
    return await _dio.get('/stats/data');
  }

  Future<Response<String>> fetchAllTerms({
    int start = 0,
    int length = 1000,
    String? search,
    int? langId,
  }) async {
    final data = {
      'draw': 1,
      'start': start,
      'length': length,
      'columns[0][data]': '0',
      'columns[0][name]': 'WoText',
      'columns[0][searchable]': 'true',
      'columns[0][orderable]': 'true',
      'columns[0][search][value]': '',
      'columns[0][search][regex]': 'false',
      'columns[1][data]': '1',
      'columns[1][name]': 'WoTranslation',
      'columns[1][searchable]': 'true',
      'columns[1][orderable]': 'true',
      'columns[2][data]': '2',
      'columns[2][name]': 'StID',
      'columns[2][searchable]': 'true',
      'columns[2][orderable]': 'true',
      'search[value]': search ?? '',
      'search[regex]': 'false',
      'filtAgeMin': '0',
      'filtAgeMax': '',
      'filtStatusMin': '0',
      'filtStatusMax': '99',
      'filtLanguage': langId?.toString() ?? '0',
      'filtText': search ?? '',
      'filtTermIDs': '',
      'parentags': '',
      'included_parentags': '',
      'excluded_parentags': '',
    };

    return await _dio.post<String>(
      '/term/datatables',
      data: data,
      options: Options(contentType: Headers.formUrlEncodedContentType),
    );
  }

  Future<void> triggerAutoBackup() async {
    try {
      if (enableLogging) {
        debugPrint('AUTO BACKUP: checking settings from $baseUrl');
      }
      final settings = await BackupService.getAllSettings(baseUrl);
      final backupAuto = settings['backup_auto'];
      final lastBackup = settings['lastbackup'];
      final shouldTrigger = shouldTriggerAutoBackup(settings, DateTime.now());

      if (enableLogging) {
        debugPrint(
          'AUTO BACKUP: backup_auto=$backupAuto, lastbackup=$lastBackup, shouldTrigger=$shouldTrigger',
        );
      }

      if (shouldTrigger) {
        if (enableLogging) {
          debugPrint('AUTO BACKUP: triggering automatic backup request');
        }
        await _dio.post('/backup/do_backup', data: {'type': 'automatic'});
        if (enableLogging) {
          debugPrint('AUTO BACKUP: backup request completed');
        }
        // Mirror the newest backup into the user-chosen external SAF
        // folder (if any) so a durable copy survives clear-data/uninstall.
        try {
          final exported =
              await BackupService.exportLatestBackupToFolder(baseUrl);
          if (enableLogging) {
            debugPrint('AUTO BACKUP: exported to folder: $exported');
          }
        } catch (e) {
          if (enableLogging) {
            debugPrint('AUTO BACKUP: folder export failed: $e');
          }
        }
      } else {
        if (enableLogging) {
          debugPrint('AUTO BACKUP: skipped');
        }
      }
    } catch (e) {
      if (enableLogging) {
        debugPrint('AUTO BACKUP: failed with error: $e');
      }
      // Silently fail on backup errors - don't block app launch
    }
  }

  @visibleForTesting
  static bool shouldTriggerAutoBackup(
    Map<String, dynamic> settings,
    DateTime now,
  ) {
    if (!_settingIsEnabled(settings['backup_auto'])) {
      return false;
    }

    final lastBackupTimestamp = _parseUnixTimestamp(settings['lastbackup']);
    if (lastBackupTimestamp == null) {
      return true;
    }

    final nowSeconds = now.millisecondsSinceEpoch ~/ 1000;
    final twentyFourHoursAgo = nowSeconds - (24 * 60 * 60);
    return lastBackupTimestamp < twentyFourHoursAgo;
  }

  static bool _settingIsEnabled(dynamic value) {
    if (value is bool) return value;
    if (value is num) return value != 0;
    if (value is String) {
      final normalized = value.trim().toLowerCase();
      return normalized == '1' ||
          normalized == 'true' ||
          normalized == 'y' ||
          normalized == 'yes' ||
          normalized == 'on';
    }
    return false;
  }

  static int? _parseUnixTimestamp(dynamic value) {
    if (value is int) return value;
    if (value is num) return value.toInt();
    if (value is String) {
      final trimmed = value.trim();
      if (trimmed.isEmpty) return null;
      return int.tryParse(trimmed);
    }
    return null;
  }
}
