import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter/foundation.dart';
import 'package:bs58/bs58.dart';
import 'dart:convert';
import '../models/subscription.dart';
import 'config_service.dart';
import 'source_list_codec.dart';

final subscriptionServiceProvider = Provider((ref) => SubscriptionService(ref.read(configServiceProvider)));

class SubscriptionService {
  final Dio _dio = Dio();
  final ConfigService _configService;

  SubscriptionService(this._configService);

  Future<void> syncFromUrl(String url, {String? subscriptionId}) async {
    try {
      final response = await _dio.get(url);
      var data = response.data;

      // 如果返回的是字符串，尝试 Base58 解码
      if (data is String) {
        data = _tryDecode(data);
        try {
          data = jsonDecode(data);
        } catch (e) {
          debugPrint('JSON 解析失败: $e');
        }
      }

      if (data is Map || data is List) {
        await importFromJson(data, subscriptionId: subscriptionId);
      } else {
        throw const FormatException('订阅内容不是有效的 JSON');
      }
    } catch (e) {
      throw Exception('订阅同步失败: $e');
    }
  }

  String _tryDecode(String content) {
    try {
      // 尝试 Base58 解码
      final decodedBytes = base58.decode(content.trim());
      return utf8.decode(decodedBytes);
    } catch (e) {
      // 如果解码失败，可能原本就是明文 JSON，直接返回
      debugPrint('Base58 解码跳过或失败: $e');
      return content;
    }
  }

  Future<void> refreshSubscription(Subscription sub) async {
    // 1. 先清除该订阅旧数据
    await _removeSubscriptionData(sub.id);

    // 2. 重新下载
    await syncFromUrl(sub.url, subscriptionId: sub.id);

    // 3. 更新时间
    final subs = await _configService.getSubscriptions();
    final index = subs.indexWhere((s) => s.id == sub.id);
    if (index != -1) {
      subs[index] = subs[index].copyWith(lastUpdate: DateTime.now());
      await _configService.saveSubscriptions(subs);
    }
  }

  Future<void> _removeSubscriptionData(String subId) async {
    await _configService.removeSubscriptionData(subId);
  }

  Future<void> checkAndRefreshAutoUpdateSubscriptions() async {
    final subs = await _configService.getSubscriptions();
    final now = DateTime.now();
    for (var sub in subs) {
      if (sub.autoUpdate && sub.enabled) {
        // 如果没更新过，或者超过 24 小时
        if (sub.lastUpdate == null || now.difference(sub.lastUpdate!).inHours >= 24) {
          try {
            await refreshSubscription(sub);
          } catch (e) {
            debugPrint('自动更新订阅失败 (${sub.name}): $e');
          }
        }
      }
    }
  }

  /// 导入订阅 JSON（LibreTV-SourceList 格式，同时兼容 EchoTV 旧格式）。
  Future<void> importFromJson(dynamic json, {String? subscriptionId}) async {
    final parsed = SourceListCodec.parse(json, subscriptionId: subscriptionId);

    // 1. 处理视频源（按 API 去重，保留后面的新数据）
    if (parsed.sites.isNotEmpty) {
      final currentSites = await _configService.getSitesAll();
      final mergedSites = [...currentSites, ...parsed.sites];
      final uniqueSites = { for (var s in mergedSites) s.api: s }.values.toList();
      await _configService.saveSites(uniqueSites);
    }

    // 2. 处理直播源（按 URL 去重）
    if (parsed.liveSources.isNotEmpty) {
      final currentLives = await _configService.getLiveSourcesAll();
      final mergedLives = [...currentLives, ...parsed.liveSources];
      final uniqueLives = { for (var l in mergedLives) l.url: l }.values.toList();
      await _configService.saveLiveSources(uniqueLives);
    }

    // 3. 处理分类映射（按 name 去重）
    if (parsed.categories.isNotEmpty) {
      final currentCats = await _configService.getCategoriesAll();
      final mergedCats = [...currentCats, ...parsed.categories];
      final uniqueCats = { for (var c in mergedCats) c.name: c }.values.toList();
      await _configService.saveCategories(uniqueCats);
    }
  }
}
