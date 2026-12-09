import 'dart:async';

import 'package:flutter/foundation.dart';

import '../core/crawler/base_provider.dart';

import '../core/crawler/crawler_engine.dart';
import '../core/session.dart';
import '../models/models.dart';

/// 内容发现 / 搜索 / 源 状态
///
/// 内容由用户安装的 APK 或 JSON 插件获取，无私有服务端。
class ContentStore extends ChangeNotifier {
  ContentStore({this._session, BaseProvider? Function(String)? providerFor})
    : _customProvider = providerFor != null,
      _providerFor = providerFor ?? CrawlerEngine.instance.providerFor;

  final BaseProvider? Function(String) _providerFor;
  final bool _customProvider;
  bool _hasProvider(String id) => _customProvider
      ? _providerFor(id) != null
      : CrawlerEngine.instance.hasLocalAdapter(id);
  Timer? _searchPublishTimer;
  bool _automaticSource = true;
  bool get automaticSource => _automaticSource;
  String? _loadMoreError;
  String? get loadMoreError => _loadMoreError;
  int _searchCompleted = 0;
  int _searchTotal = 0;
  int get searchCompleted => _searchCompleted;
  int get searchTotal => _searchTotal;
  final Map<String, int> _latency = {};
  int? sourceLatency(String id) => _latency[id];
  bool _disposed = false;

  @override
  void dispose() {
    _disposed = true;
    _searchPublishTimer?.cancel();
    _discoverGeneration++;
    _searchGeneration++;
    super.dispose();
  }

  Future<void> selectAutomaticSource() async {
    _automaticSource = true;
    _genre = _status = _region = null;
    _items = [];
    await refresh();
  }

  SourceInfo? sourceForItem(Map<String, dynamic> item) =>
      CrawlerEngine.instance.sourceInfo(item['source']?.toString() ?? '');

  /// 可选：用于读取用户默认线路习惯
  AppSession? _session;

  void bindSession(AppSession session) {
    _session = session;
  }

  List<SourceInfo> _sources = const [];
  Map<String, Object?> _sourceProviders = const {};
  ContentType _contentType = ContentType.comic;
  String? _selectedSourceId;
  String _view = 'all';
  String? _genre;
  String? _status;
  String? _region;
  String _sort = 'update';
  int _page = 1;
  List<Map<String, dynamic>> _items = [];
  bool _loading = false;
  bool _loadingMore = false;
  bool _hasMore = true;
  String? _error;
  final Map<String, String> _sourceFailures = {};
  String? sourceFailure(String id) => _sourceFailures[id];
  int _discoverGeneration = 0;
  int _searchGeneration = 0;

  /// discover 内存缓存：key = cacheKey, value = (items, timestamp)
  /// 避免切回首页 / 切视图时重复抓取源站
  static const _kCacheTtl = Duration(minutes: 5);
  final Map<String, _DiscoverCache> _discoverCache = {};

  List<SourceInfo> get sources => _sources;
  ContentType get contentType => _contentType;
  String? get selectedSourceId => _selectedSourceId;
  String get view => _view;
  String? get genre => _genre;
  String? get status => _status;
  String? get region => _region;
  String get sort => _sort;
  List<Map<String, dynamic>> get items => _items;
  String? _featuredKey;
  Map<String, dynamic> get featuredItem {
    for (final item in _items.take(5)) {
      if ('${item['source']}::${item['work_id']}' == _featuredKey) return item;
    }
    return _items.isEmpty ? const {} : _items.first;
  }

  void setFeaturedItem(Map<String, dynamic> item) {
    _featuredKey = '${item['source']}::${item['work_id']}';
    notifyListeners();
  }

  bool get loading => _loading;
  bool get loadingMore => _loadingMore;
  bool get hasMore => _hasMore;
  String? get error => _error;

  SourceInfo? get selectedSource {
    if (_sources.isEmpty) return null;
    if (_selectedSourceId == null) {
      final ready = _sources.where((s) => s.ready).toList();
      if (ready.isEmpty) return null;
      return ready.firstWhere((s) => s.isDefault, orElse: () => ready.first);
    }
    for (final source in _sources) {
      if (source.id == _selectedSourceId) return source;
    }
    return null;
  }

  Future<void> loadSources() async {
    try {
      _sources = CrawlerEngine.instance.listSourceInfos(
        contentType: _contentType == ContentType.comic ? 'comic' : 'novel',
      );
      _error = null;
      // 优先用户习惯线路，再 isDefault，再首个 ready
      if (_selectedSourceId == null ||
          selectedSource == null ||
          !selectedSource!.ready) {
        _selectedSourceId = _pickPreferredSourceId();
      }
      _normalizeView();
      _sourceProviders = {
        for (final source in _sources)
          source.id: _customProvider
              ? _providerFor(source.id)
              : CrawlerEngine.instance.sourceDef(source.id),
      };
      notifyListeners();
    } catch (e) {
      _error = e.toString();
      notifyListeners();
    }
  }

  /// A plugin replacement/removal invalidates pending lists and search results.
  /// Pinning alone retains both the provider instances and the visible feed.
  Future<void> applyPluginChanges() async {
    if (_disposed) return;
    final previous = _sourceProviders;
    await loadSources();
    if (_disposed) return;
    final changed =
        previous.length != _sourceProviders.length ||
        previous.entries.any(
          (e) => !identical(e.value, _sourceProviders[e.key]),
        );
    if (!changed) return;
    _discoverGeneration++;
    clearSearch();
    _discoverCache.clear();
    _items = [];
    _featuredKey = null;
    _page = 1;
    _hasMore = true;
    _loading = _loadingMore = false;
    _error = _loadMoreError = null;
    _genre = _status = _region = null;
    notifyListeners();
    await refresh();
  }

  String? _pickPreferredSourceId() {
    final ready = _sources.where((s) => s.ready).toList();
    if (ready.isEmpty) return null;
    final pref = _contentType == ContentType.comic
        ? (_session?.preferredComicSource ?? '')
        : (_session?.preferredNovelSource ?? '');
    if (pref.isNotEmpty) {
      for (final s in ready) {
        if (s.id == pref || s.internalId == pref) return s.id;
      }
      // 旧偏好已下线（如 xbiquge 与 biqugetop 合并）→ 回落默认
    }
    return ready.firstWhere((s) => s.isDefault, orElse: () => ready.first).id;
  }

  void setContentType(ContentType type) {
    if (_contentType == type) return;
    _discoverGeneration++;
    clearSearch();
    _contentType = type;
    _automaticSource = true;
    _selectedSourceId = null;
    _genre = _status = _region = null;
    _sort = 'update';
    _items = [];
    _page = 1;
    _hasMore = true;
    notifyListeners();
    loadSources().then((_) {
      if (!_disposed) refresh();
    });
  }

  /// Select the installed provider before navigating out of plugin management.
  /// Changing type here must not start an automatic race against that choice.
  Future<void> openPluginSource(String id, ContentType type) async {
    if (_contentType != type) {
      _discoverGeneration++;
      clearSearch();
      _contentType = type;
      _selectedSourceId = null;
      _automaticSource = true;
      _genre = _status = _region = null;
      _sort = 'update';
      _items = [];
      _loading = _loadingMore = false;
    }
    await loadSources();
    if (_disposed) return;
    if (!_sources.any((s) => s.id == id && s.ready)) {
      throw StateError('此来源尚未就绪，请重新启用插件');
    }
    selectSource(id);
  }

  void selectSource(String id) {
    if (_selectedSourceId == id && !_automaticSource) return;
    if (!_sources.any((source) => source.id == id && source.ready)) return;
    _automaticSource = false;
    // A source switch is a new request context. Never leave cards from the
    // previous source on screen: if the new source fails, stale cards make
    // the tap look ignored and can navigate with the wrong SourceInfo.
    _discoverGeneration++;
    clearSearch();
    _selectedSourceId = id;
    _normalizeView();
    _items = [];
    _page = 1;
    _hasMore = true;
    _loading = false;
    _loadingMore = false;
    _error = null;
    _genre = null;
    _status = null;
    _region = null;
    // 顺便记为该内容类型的默认习惯（本地即时生效）
    final sess = _session;
    if (sess != null) {
      if (_contentType == ContentType.comic) {
        sess.setPreferredComicSource(id);
      } else {
        sess.setPreferredNovelSource(id);
      }
    }
    notifyListeners();
    refresh();
  }

  void setView(String v) {
    if (_view == v) return;
    _view = v;
    _normalizeView();
    notifyListeners();
    refresh();
  }

  /// Apply a category choice atomically. The source must stay fixed while the
  /// result loads; an automatic race could otherwise drop unsupported filters.
  Future<void> explore({
    required String sourceId,
    String? view,
    String? genre,
    String? status,
    String? region,
    String? sort,
  }) {
    final matches = _sources.where(
      (s) => s.id == sourceId && s.ready && s.contentType == _contentType,
    );
    if (matches.isEmpty) throw ArgumentError('该线路当前不可用，请重新选择');
    final source = matches.first;
    if (!source.capabilities.contains('discover')) {
      throw ArgumentError('该线路暂未提供分类浏览');
    }
    String? normalized(String? value) =>
        value == null || value.isEmpty || value == '全部' ? null : value;
    final filters = {
      'genre': normalized(genre),
      'status': normalized(status),
      'region': normalized(region),
      'sort': normalized(sort),
    };
    for (final entry in filters.entries) {
      if (entry.value != null &&
          !(source.filterOptions[entry.key] ?? const []).contains(
            entry.value,
          )) {
        throw ArgumentError('该线路不支持所选筛选，请重新选择');
      }
    }
    if (view != null && !source.discoverViews.contains(view)) {
      throw ArgumentError('该线路不支持所选浏览入口');
    }
    _discoverGeneration++;
    clearSearch();
    _automaticSource = false;
    _selectedSourceId = source.id;
    _view =
        view ??
        (source.discoverViews.contains('updates')
            ? 'updates'
            : source.discoverViews.firstOrNull ?? 'updates');
    _genre = filters['genre'];
    _status = filters['status'];
    _region = filters['region'];
    _sort = filters['sort'] ?? 'update';
    _items = [];
    _page = 1;
    _hasMore = true;
    _loading = _loadingMore = false;
    _error = _loadMoreError = null;
    final session = _session;
    if (_contentType == ContentType.comic) {
      session?.setPreferredComicSource(source.id);
    } else {
      session?.setPreferredNovelSource(source.id);
    }
    return refresh();
  }

  void _normalizeView() {
    final views = selectedSource?.discoverViews ?? const <String>[];
    if (views.isNotEmpty && !views.contains(_view)) {
      _view = views.contains('updates') ? 'updates' : views.first;
    }
  }

  void setFilter({
    String? genre,
    String? status,
    String? region,
    String? sort,
  }) {
    // 「全部」与 null 等价，避免筛选栏脏状态
    String? norm(String? v) => (v == null || v.isEmpty || v == '全部') ? null : v;
    _genre = norm(genre);
    _status = norm(status);
    _region = norm(region);
    if (sort != null) _sort = sort;
    notifyListeners();
    refresh();
  }

  void clearFilter() {
    _genre = null;
    _status = null;
    _region = null;
    notifyListeners();
    refresh();
  }

  Future<void> refresh() async {
    final generation = ++_discoverGeneration;
    _exhaustedDiscoverySources.clear();
    _loadingMore = false;
    _loadMoreError = null;
    if (_automaticSource &&
        _genre == null &&
        _status == null &&
        _region == null) {
      await _raceDiscovery(generation);
      return;
    }
    final src = selectedSource;
    if (src == null) {
      _error = '暂无可用线路，请稍后再试';
      notifyListeners();
      return;
    }
    final provider = _providerFor(src.id);
    if (provider == null) {
      _error = '该线路暂无本地爬虫实现';
      notifyListeners();
      return;
    }

    // 命中缓存：立即展示旧数据，不转圈；后台静默刷新
    final requestView = _view;
    final requestGenre = _genre;
    final requestStatus = _status;
    final requestRegion = _region;
    final requestSort = _sort;
    final requestCacheKey = _cacheKey();
    final cacheHit = _tryCache(requestCacheKey);
    if (cacheHit) {
      notifyListeners();
      // 后台静默刷新（不设 _loading，避免闪骨架屏）
      _silentRefresh(
        provider: provider,
        src: src,
        generation: generation,
        cacheKey: requestCacheKey,
        view: requestView,
        genre: requestGenre,
        status: requestStatus,
        region: requestRegion,
        sort: requestSort,
      );
      return;
    }

    _page = 1;
    _hasMore = true;
    _loading = true;
    _error = null;
    notifyListeners();
    try {
      final items = await provider
          .discover(
            view: requestView,
            page: 1,
            genre: requestGenre,
            status: requestStatus,
            region: requestRegion,
            sort: requestSort,
          )
          .timeout(const Duration(seconds: 15));
      if (generation != _discoverGeneration) return;
      if (items.isEmpty &&
          requestGenre == null &&
          requestStatus == null &&
          requestRegion == null) {
        throw StateError('该来源没有返回作品，可能已变更页面或暂时不可用，请切换来源');
      }
      _sourceFailures.remove(src.id);
      // 下拉刷新必须整表替换 + 去重，避免重复卡片
      _items = _dedupeByWorkId(_normalizeItems(items, src.id));
      _saveCache(requestCacheKey, _items);
      _hasMore = _items.isNotEmpty;
      _loading = false;
      notifyListeners();
    } catch (e) {
      if (generation != _discoverGeneration) return;
      _error = e.toString();
      _sourceFailures[src.id] = _error!;
      _loading = false;
      notifyListeners();
    }
  }

  /// 后台静默刷新（有缓存时使用，不显示 loading）
  Future<void> _silentRefresh({
    required dynamic provider,
    required SourceInfo src,
    required int generation,
    required String cacheKey,
    required String view,
    required String? genre,
    required String? status,
    required String? region,
    required String sort,
  }) async {
    try {
      final items = await provider
          .discover(
            view: view,
            page: 1,
            genre: genre,
            status: status,
            region: region,
            sort: sort,
          )
          .timeout(const Duration(seconds: 15));
      if (generation != _discoverGeneration) return;
      final normalized = _dedupeByWorkId(_normalizeItems(items, src.id));
      if (normalized.isNotEmpty && _page == 1 && !_loadingMore) {
        _items = normalized;
        _saveCache(cacheKey, _items);
        _hasMore = true;
        notifyListeners();
      }
    } catch (_) {
      // 静默失败，保留旧缓存数据
    }
  }

  Future<void> loadMore() async {
    if (_loadingMore || !_hasMore || _loading) return;
    final src = selectedSource;
    if (src == null) return;
    final provider = _providerFor(src.id);
    if (provider == null) return;
    final generation = _discoverGeneration;
    final requestView = _view;
    final requestGenre = _genre;
    final requestStatus = _status;
    final requestRegion = _region;
    final requestSort = _sort;
    _loadingMore = true;
    _loadMoreError = null;
    notifyListeners();
    try {
      final next = _page + 1;
      final items = await provider
          .discover(
            view: requestView,
            page: next,
            genre: requestGenre,
            status: requestStatus,
            region: requestRegion,
            sort: requestSort,
          )
          .timeout(const Duration(seconds: 20));
      if (generation != _discoverGeneration) return;
      final normalized = _normalizeItems(items, src.id);
      if (normalized.isEmpty) {
        _hasMore = false;
      } else {
        final before = _items.length;
        _items = _dedupeByWorkId([..._items, ...normalized]);
        // 本页全是重复 → 视为没有更多（路线3/5 分页失效时常见）
        if (_items.length == before) {
          _hasMore = false;
        } else {
          _page = next;
          _hasMore = true;
        }
      }
      if (!_hasMore &&
          _automaticSource &&
          requestGenre == null &&
          requestStatus == null &&
          requestRegion == null) {
        _exhaustedDiscoverySources.add(src.id);
        await _raceDiscovery(generation, append: true);
      }
      if (generation != _discoverGeneration || _disposed) return;
      _loadingMore = false;
      notifyListeners();
    } catch (e) {
      if (generation != _discoverGeneration) return;
      _loadingMore = false;
      _loadMoreError = '下一页加载失败，请点击重试';
      notifyListeners();
    }
  }

  /// 将爬虫返回的 Work dict 列表统一规范化为 UI 用的 item 结构
  List<Map<String, dynamic>> _normalizeItems(
    List<Map<String, dynamic>> items,
    String srcId,
  ) {
    return items
        .map((e) {
          final item = Map<String, dynamic>.from(e);
          if (!item.containsKey('source') ||
              item['source'] == null ||
              item['source'].toString().isEmpty) {
            item['source'] = srcId;
          }
          if (!item.containsKey('work_id') || item['work_id'] == null) {
            item['work_id'] = item['book_id'] ?? item['id'] ?? '';
          }
          return item;
        })
        .toList(growable: false);
  }

  /// 按 source+work_id 去重，保序
  List<Map<String, dynamic>> _dedupeByWorkId(List<Map<String, dynamic>> items) {
    final seen = <String>{};
    final out = <Map<String, dynamic>>[];
    for (final it in items) {
      final src = it['source']?.toString() ?? '';
      final wid = it['work_id']?.toString() ?? '';
      if (wid.isEmpty) continue;
      final key = '$src::$wid';
      if (!seen.add(key)) continue;
      out.add(it);
    }
    return out;
  }

  /// 构造 discover 缓存 key（源 + 视图 + 筛选条件）
  String _cacheKey() {
    final src = _selectedSourceId ?? '';
    return '$src|$_view|${_genre ?? ''}|${_status ?? ''}|${_region ?? ''}|$_sort';
  }

  /// 尝试读缓存；命中且未过期则直接展示，后台静默刷新
  bool _tryCache(String key) {
    final c = _discoverCache[key];
    if (c == null) return false;
    if (DateTime.now().difference(c.time) > _kCacheTtl) return false;
    _items = List.of(c.items);
    _page = 1;
    _hasMore = true;
    _loading = false;
    _error = null;
    return true;
  }

  void _saveCache(String key, List<Map<String, dynamic>> items) {
    _discoverCache[key] = _DiscoverCache(
      items: List.of(items),
      time: DateTime.now(),
    );
  }

  /// 强制刷新（下拉刷新时调用，跳过缓存）
  Future<void> forceRefresh() async {
    await loadSources();
    _discoverCache.remove(_cacheKey());
    await refresh();
  }

  final Set<String> _exhaustedDiscoverySources = {};

  Future<void> _raceDiscovery(int generation, {bool append = false}) async {
    if (!append) _loading = true;
    _error = null;
    _page = 1;
    _hasMore = true;
    notifyListeners();
    final candidates = _sources
        .where(
          (s) =>
              s.ready &&
              !_exhaustedDiscoverySources.contains(s.id) &&
              s.status == 'ready' &&
              s.capabilities.contains('discover') &&
              _hasProvider(s.id),
        )
        .toList();
    candidates.sort(
      (a, b) => (_latency[a.id] ?? 999999).compareTo(_latency[b.id] ?? 999999),
    );
    final completion = Completer<void>();
    var next = 0;
    var won = false;
    Future<void> worker() async {
      while (!_disposed &&
          generation == _discoverGeneration &&
          !won &&
          next < candidates.length) {
        final source = candidates[next++];
        final views = source.discoverViews;
        final requestView = views.contains(_view)
            ? _view
            : views.contains('updates')
            ? 'updates'
            : views.isEmpty
            ? 'updates'
            : views.first;
        final timer = Stopwatch()..start();
        try {
          final result = await _providerFor(source.id)!
              .discover(view: requestView)
              .timeout(const Duration(seconds: 22));
          if (_disposed || generation != _discoverGeneration) return;
          final valid = _dedupeByWorkId(_normalizeItems(result, source.id));
          if (valid.isEmpty) throw StateError('未返回作品');
          _latency[source.id] = timer.elapsedMilliseconds;
          _sourceFailures.remove(source.id);
          if (!won) {
            won = true;
            _selectedSourceId = source.id;
            _view = requestView;
            _items = append ? _dedupeByWorkId([..._items, ...valid]) : valid;
            _loading = false;
            _hasMore = true;
            _saveCache(_cacheKey(), valid);
            notifyListeners();
            completion.complete();
          }
        } catch (e) {
          if (!_disposed && generation == _discoverGeneration) {
            _sourceFailures[source.id] = e.toString();
          }
        }
      }
    }

    unawaited(
      Future.wait(List.generate(candidates.length.clamp(0, 6), (_) => worker()))
          .whenComplete(() {
            if (!completion.isCompleted) {
              if (!_disposed && generation == _discoverGeneration) {
                _loading = false;
                if (append) {
                  _hasMore = false;
                } else {
                  _error = '这些线路暂时没有返回有效内容，请重试或手动选择线路';
                }
                notifyListeners();
              }
              completion.complete();
            }
          }),
    );
    await completion.future;
  }

  // ─── 搜索 ───────────────────────────────────────────
  String _query = '';
  List<Map<String, dynamic>> _searchResults = const [];
  List<SearchResultGroup> _searchGroups = const [];
  bool _searching = false;
  String? _searchError;

  String get query => _query;
  List<Map<String, dynamic>> get searchResults => _searchResults;
  List<SearchResultGroup> get searchGroups => _searchGroups;
  int get searchRevision => _searchGeneration;

  SearchResultGroup? searchGroupFor(String source, String workId) {
    for (final group in _searchGroups) {
      if (group.contains(source, workId)) return group;
    }
    return null;
  }

  Future<Work> fetchWork(String source, String workId) async {
    final provider = _providerFor(source);
    if (provider == null) throw StateError('该线路暂无本地爬虫实现');
    final data = await provider.getWork(workId);
    return Work.fromJson({
      ...data,
      'source': source,
      'work_id': workId,
      'content_type': provider.contentType,
    });
  }

  bool get searching => _searching;
  String? get searchError => _searchError;

  Future<void> search(String q, {String? sourceId}) async {
    _searchPublishTimer?.cancel();
    final generation = ++_searchGeneration;
    final query = q.trim();
    _query = query;
    _searchResults = const [];
    _searchGroups = const [];
    _searchError = null;
    _searchCompleted = 0;
    final candidates = _sources
        .where(
          (s) =>
              s.ready &&
              (sourceId == null || s.id == sourceId) &&
              s.capabilities.contains('search') &&
              _hasProvider(s.id),
        )
        .toList();
    candidates.sort(
      (a, b) => (_latency[a.id] ?? 999999).compareTo(_latency[b.id] ?? 999999),
    );
    _searchTotal = candidates.length;
    _searching = query.isNotEmpty && candidates.isNotEmpty;
    notifyListeners();
    if (!_searching) return;
    final rows = <String, Map<String, dynamic>>{};
    var failures = 0, next = 0;
    var dirty = false;
    var publishedFirst = false;
    Future<void> publishing = Future.value();
    bool current() => !_disposed && generation == _searchGeneration;
    Future<void> publish() {
      publishing = publishing.then((_) async {
        if (!current()) return;
        if (dirty) {
          dirty = false;
          final snapshot = List<Map<String, dynamic>>.of(rows.values);
          final groups = snapshot.length >= 500
              ? await compute(groupSearchSnapshot, (snapshot, query))
              : groupSearchResults(snapshot, query: query);
          if (!current()) return;
          _searchResults = List.unmodifiable(snapshot);
          _searchGroups = groups;
          publishedFirst = true;
        }
        _searching = _searchCompleted < _searchTotal;
        if (!_searching && failures == _searchTotal) {
          _searchError = '所有线路暂时无法搜索，请稍后重试';
        }
        notifyListeners();
      });
      return publishing;
    }

    void schedule() {
      if (_searchPublishTimer?.isActive == true) return;
      _searchPublishTimer = Timer(
        publishedFirst ? const Duration(milliseconds: 150) : Duration.zero,
        () {
          if (current()) unawaited(publish());
        },
      );
    }

    Future<void> worker() async {
      while (current() && next < candidates.length) {
        final source = candidates[next++];
        final timer = Stopwatch()..start();
        try {
          final items = await _providerFor(source.id)!
              .search(query)
              .timeout(const Duration(seconds: 25));
          if (!current()) return;
          final valid = _normalizeItems(items, source.id);
          for (final item in valid) {
            if ((item['work_id']?.toString() ?? '').isEmpty) continue;
            final row = {
              ...item,
              'source': source.id,
              'content_type': source.contentType.name,
            };
            rows.putIfAbsent(searchRouteKey(row), () => row);
          }
          if (valid.isNotEmpty) {
            dirty = true;
            _latency[source.id] = timer.elapsedMilliseconds;
            _sourceFailures.remove(source.id);
          }
        } catch (e) {
          if (!current()) return;
          failures++;
          _sourceFailures[source.id] = e.toString();
        } finally {
          if (current()) {
            _searchCompleted++;
            schedule();
          }
        }
      }
    }

    await Future.wait(
      List.generate(candidates.length.clamp(0, 6), (_) => worker()),
    );
    if (!current()) return;
    _searchPublishTimer?.cancel();
    await publish();
  }

  /// Stop scheduling sources while keeping the results already shown.
  void stopSearch() {
    _searchPublishTimer?.cancel();
    _searchGeneration++;
    _searching = false;
    notifyListeners();
  }

  void clearBrowsingCache() {
    _searchPublishTimer?.cancel();
    _discoverGeneration++;
    _searchGeneration++;
    _discoverCache.clear();
    _items = const [];
    _featuredKey = null;
    _page = 1;
    _hasMore = true;
    _loading = _loadingMore = _searching = false;
    _query = '';
    _searchResults = const [];
    _searchGroups = const [];
    _error = _searchError = _loadMoreError = null;
    notifyListeners();
  }

  void clearSearch() {
    _searchPublishTimer?.cancel();
    _searchGeneration++;
    _query = '';
    _searching = false;
    _searchResults = const [];
    _searchGroups = const [];
    _searchError = null;
    notifyListeners();
  }

  /// 仅清空关键词，保留结果（返回搜索页时仍可看上次列表）
  void clearQueryKeepResults() {
    _searchPublishTimer?.cancel();
    _searchGeneration++;
    _query = '';
    _searching = false;
    _searchError = null;
    notifyListeners();
  }
}

/// discover 内存缓存条目
class _DiscoverCache {
  final List<Map<String, dynamic>> items;
  final DateTime time;
  _DiscoverCache({required this.items, required this.time});
}
