import '../models/site.dart';
import '../models/live.dart';

/// 订阅源解析结果
class ParsedSourceList {
  final String? name;
  final List<SiteConfig> sites;
  final List<LiveSource> liveSources;
  final List<CustomCategory> categories;

  const ParsedSourceList({
    this.name,
    required this.sites,
    required this.liveSources,
    required this.categories,
  });

  bool get isEmpty => sites.isEmpty && liveSources.isEmpty && categories.isEmpty;
}

/// 订阅源 JSON 编解码器。
///
/// 参照 LibreTV 的 LibreTV-SourceList JSON 格式（version 2）：
/// ```json
/// {
///   "name": "我的源列表",
///   "version": 2,
///   "sources": [
///     { "name": "示例点播源", "url": "https://example.com/api.php/provide/vod", "detail": "https://example.com", "isAdult": false }
///   ],
///   "liveSources": [
///     { "name": "示例直播源", "url": "https://example.com/list.m3u", "epg": "https://example.com/epg.xml.gz" }
///   ]
/// }
/// ```
///
/// 同时兼容以下旧格式：
/// - EchoTV 旧格式：`{ "api_site": { key: {...} }, "lives": { key: {...} }, "custom_category": [...] }`
/// - 裸数组：`[{ "name": "...", "url": "..." }]`（按 LibreTV 约定视为点播源列表）
class SourceListCodec {
  /// 当前订阅格式版本（新增 liveSources）
  static const int formatVersion = 2;

  /// 将站点/直播源/分类映射编码为 LibreTV-SourceList JSON。
  static Map<String, dynamic> encode({
    String? name,
    required List<SiteConfig> sites,
    required List<LiveSource> lives,
    List<CustomCategory> categories = const [],
  }) {
    final result = <String, dynamic>{
      if (name != null && name.trim().isNotEmpty) 'name': name.trim(),
      'version': formatVersion,
      'sources': sites.map((s) {
        final item = <String, dynamic>{
          'name': s.name,
          'url': s.api,
        };
        if (s.detail != null && s.detail!.trim().isNotEmpty) {
          item['detail'] = s.detail!.trim();
        }
        item['isAdult'] = s.isAdult;
        return item;
      }).toList(),
      'liveSources': lives.map((l) {
        final item = <String, dynamic>{
          'name': l.name,
          'url': l.url,
        };
        if (l.epg != null && l.epg!.trim().isNotEmpty) {
          item['epg'] = l.epg!.trim();
        }
        if (l.ua != null && l.ua!.trim().isNotEmpty) {
          item['ua'] = l.ua!.trim();
        }
        return item;
      }).toList(),
    };

    // EchoTV 扩展字段：分类映射（LibreTV 端会忽略未知字段）
    if (categories.isNotEmpty) {
      result['custom_category'] = categories.map((c) {
        return <String, dynamic>{
          'name': c.name,
          'type': c.type,
          'query': c.query,
          if (c.disabled) 'disabled': true,
        };
      }).toList();
    }

    return result;
  }

  /// 解析订阅 JSON（支持 LibreTV 新格式、EchoTV 旧格式与裸数组）。
  static ParsedSourceList parse(dynamic json, {String? subscriptionId}) {
    final from = subscriptionId != null ? 'subscription' : 'custom';
    final sites = <SiteConfig>[];
    final lives = <LiveSource>[];
    final cats = <CustomCategory>[];

    // 1. 裸数组：按 LibreTV 约定视为点播源列表
    if (json is List) {
      _parseSiteArray(json, sites, from: from, subscriptionId: subscriptionId);
      if (sites.isEmpty) {
        throw const FormatException('订阅内容格式不正确（缺少 sources / liveSources 数组）');
      }
      return ParsedSourceList(
        sites: _dedupeSites(sites),
        liveSources: lives,
        categories: cats,
      );
    }

    if (json is! Map) {
      throw const FormatException('订阅内容格式不正确（应为 JSON 对象或数组）');
    }

    final map = Map<String, dynamic>.from(json);
    final rawName = map['name'] ?? map['site_name'];
    final listName = _optionalString(rawName);

    final hasSources = map['sources'] is List;
    final hasLiveSources = map['liveSources'] is List;
    final hasLegacySites = map['api_site'] is Map;
    final hasLegacyLives = map['lives'] is Map;
    final hasCategories = map['custom_category'] is List;

    if (!hasSources && !hasLiveSources && !hasLegacySites && !hasLegacyLives && !hasCategories) {
      throw const FormatException('订阅内容格式不正确（缺少 sources / liveSources 数组）');
    }

    // 2. LibreTV 新格式：sources 数组（点播源）
    if (hasSources) {
      _parseSiteArray(map['sources'] as List, sites, from: from, subscriptionId: subscriptionId);
    }
    // 3. EchoTV 旧格式：api_site 映射（点播源）
    if (hasLegacySites) {
      _parseLegacySiteMap(map['api_site'] as Map, sites, from: from, subscriptionId: subscriptionId);
    }
    // 4. LibreTV 新格式：liveSources 数组（直播源）
    if (hasLiveSources) {
      _parseLiveArray(map['liveSources'] as List, lives, from: from, subscriptionId: subscriptionId);
    }
    // 5. EchoTV 旧格式：lives 映射（直播源）
    if (hasLegacyLives) {
      _parseLegacyLiveMap(map['lives'] as Map, lives, from: from, subscriptionId: subscriptionId);
    }
    // 6. EchoTV 扩展：分类映射
    if (hasCategories) {
      for (final raw in map['custom_category'] as List) {
        if (raw is! Map) continue;
        final c = Map<String, dynamic>.from(raw);
        final name = _optionalString(c['name']);
        if (name == null) continue;
        cats.add(CustomCategory(
          name: name,
          type: _optionalString(c['type']) ?? 'movie',
          query: _optionalString(c['query']) ?? '',
          from: from,
          disabled: c['disabled'] == true,
          subscriptionId: subscriptionId,
        ));
      }
    }

    final parsed = ParsedSourceList(
      name: listName,
      sites: _dedupeSites(sites),
      liveSources: _dedupeLives(lives),
      categories: _dedupeCategories(cats),
    );

    if (parsed.isEmpty) {
      throw const FormatException('订阅内容为空');
    }

    return parsed;
  }

  // --- 解析实现 ---

  static void _parseSiteArray(
    List raw,
    List<SiteConfig> sites, {
    required String from,
    String? subscriptionId,
  }) {
    for (final item in raw) {
      if (item is! Map) continue;
      final m = Map<String, dynamic>.from(item);
      final url = _normalizeUrl(m['url'] ?? m['api'], trimTrailingSlash: true);
      if (url == null) continue;
      sites.add(SiteConfig(
        key: url,
        name: _optionalString(m['name']) ?? _hostnameOf(url),
        api: url,
        detail: _optionalString(m['detail']),
        isAdult: m['isAdult'] == true,
        from: from,
        subscriptionId: subscriptionId,
      ));
    }
  }

  static void _parseLegacySiteMap(
    Map raw,
    List<SiteConfig> sites, {
    required String from,
    String? subscriptionId,
  }) {
    raw.forEach((key, val) {
      if (val is! Map) return;
      final m = Map<String, dynamic>.from(val);
      final api = _optionalString(m['api']) ?? _optionalString(m['url']);
      if (api == null) return;
      final mapKey = key.toString();
      sites.add(SiteConfig(
        key: mapKey.isNotEmpty ? mapKey : api,
        name: _optionalString(m['name']) ?? (mapKey.isNotEmpty ? mapKey : _hostnameOf(api)),
        api: api,
        detail: _optionalString(m['detail']),
        isAdult: m['isAdult'] == true,
        from: from,
        subscriptionId: subscriptionId,
      ));
    });
  }

  static void _parseLiveArray(
    List raw,
    List<LiveSource> lives, {
    required String from,
    String? subscriptionId,
  }) {
    for (final item in raw) {
      if (item is! Map) continue;
      final m = Map<String, dynamic>.from(item);
      final url = _normalizeUrl(m['url'] ?? m['api'], trimTrailingSlash: false);
      if (url == null) continue;
      lives.add(LiveSource(
        key: url,
        name: _optionalString(m['name']) ?? _hostnameOf(url),
        url: url,
        ua: _optionalString(m['ua']),
        epg: _normalizeUrl(m['epg'], trimTrailingSlash: false),
        from: from,
        subscriptionId: subscriptionId,
      ));
    }
  }

  static void _parseLegacyLiveMap(
    Map raw,
    List<LiveSource> lives, {
    required String from,
    String? subscriptionId,
  }) {
    raw.forEach((key, val) {
      if (val is! Map) return;
      final m = Map<String, dynamic>.from(val);
      final url = _optionalString(m['url']) ?? _optionalString(m['api']);
      if (url == null) return;
      final mapKey = key.toString();
      lives.add(LiveSource(
        key: mapKey.isNotEmpty ? mapKey : url,
        name: _optionalString(m['name']) ?? (mapKey.isNotEmpty ? mapKey : _hostnameOf(url)),
        url: url,
        ua: _optionalString(m['ua']),
        epg: _optionalString(m['epg']),
        from: from,
        subscriptionId: subscriptionId,
      ));
    });
  }

  // --- 工具方法 ---

  /// 规范化为 http(s) 地址；trimTrailingSlash 控制是否去掉尾部斜杠（点播去、直播保留）。
  /// 尾部空的 `?` / `#` 一并剥掉，规则与 LibreTV 保持一致。
  static String? _normalizeUrl(dynamic raw, {required bool trimTrailingSlash}) {
    if (raw is! String) return null;
    var url = raw.trim();
    if (url.isEmpty) return null;
    url = url.replaceAll(RegExp(r'[?#]+$'), '');
    if (trimTrailingSlash) {
      url = url.replaceAll(RegExp(r'/+$'), '');
    }
    return url.isEmpty ? null : url;
  }

  static String? _optionalString(dynamic raw) {
    if (raw is String && raw.trim().isNotEmpty) return raw.trim();
    return null;
  }

  static String _hostnameOf(String url) {
    try {
      final uri = Uri.parse(url);
      if (uri.host.isNotEmpty) return uri.host;
    } catch (_) {
      // ignore
    }
    return url;
  }

  static List<SiteConfig> _dedupeSites(List<SiteConfig> sites) {
    return { for (final s in sites) s.api: s }.values.toList();
  }

  static List<LiveSource> _dedupeLives(List<LiveSource> lives) {
    return { for (final l in lives) l.url: l }.values.toList();
  }

  static List<CustomCategory> _dedupeCategories(List<CustomCategory> cats) {
    return { for (final c in cats) c.name ?? '': c }.values.toList();
  }
}
