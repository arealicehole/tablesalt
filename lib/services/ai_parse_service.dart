import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:intl/intl.dart';

/// Thrown when AI parse is misconfigured or the model call fails.
class AiParseException implements Exception {
  const AiParseException(this.message);
  final String message;

  @override
  String toString() => 'AiParseException: $message';
}

/// One attached screenshot for multimodal parse.
class AiParseImage {
  const AiParseImage({required this.bytes, required this.mime, this.name = ''});
  final List<int> bytes;
  final String mime;
  final String name;
}

/// Ports `ai_parser.py` semantics: normalize + JSON extract + multimodal parse.
class AiParseService {
  AiParseService();

  /// No baked-in default — Frank sets Parse/Vision model in Settings.
  /// Verified on Nous (2026-12-18): text `upstage/solar-mini-4-5`;
  /// vision `openai/gpt-4o-mini`, `meta-llama/llama-4-scout`.
  /// Dead: `inclusionai/ling-3.0-flash-vl` (404).

  static const Set<String> _validTypes = <String>{'buy', 'sell', 'swap', 'spend'};
  static const Map<String, String> _validTypesOut = <String, String>{
    'buy': 'Buy',
    'sell': 'Sell',
    'swap': 'Swap',
    'spend': 'Spend',
  };

  static String _normalizeSymbol(dynamic sym) {
    if (sym == null) return '';
    final s = sym.toString().trim().toUpperCase().replaceAll(' ', '_');
    return s.length <= 20 ? s : s.substring(0, 20);
  }

  static double _normalizeAmount(dynamic val) {
    if (val == null) return 0.0;
    final n = double.tryParse(val.toString());
    if (n == null || n < 0) return 0.0;
    return n;
  }

  static String? _normalizeDate(dynamic val) {
    if (val == null) return null;
    final s = val.toString().trim();
    if (s.isEmpty) return null;
    const formats = <String>[
      'yyyy-MM-dd',
      'MM/dd/yyyy',
      'yyyy/MM/dd',
      'yyyy.MM.dd',
      'dd-MMM-yyyy',
      'MMM dd yyyy',
    ];
    for (final fmt in formats) {
      try {
        final dt = DateFormat(fmt).parseStrict(s);
        return DateFormat('yyyy-MM-dd').format(dt);
      } catch (_) {
        continue;
      }
    }
    if (RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(s)) return s;
    return null;
  }

  /// Normalize a raw model transaction. Returns null if unusable.
  static Map<String, dynamic>? normalizeTxn(Map<String, dynamic> obj) {
    final rawT = obj['txn_type'] ?? obj['type'] ?? obj['action'] ?? '';
    final t = rawT.toString().trim().toLowerCase();
    if (!_validTypes.contains(t)) return null;

    final out = <String, dynamic>{
      'txn_type': _validTypesOut[t]!,
      'notes': (obj['notes'] ?? '').toString().trim(),
    };
    if ((out['notes'] as String).length > 500) {
      out['notes'] = (out['notes'] as String).substring(0, 500);
    }

    final dateStr = _normalizeDate(obj['date'] ?? obj['timestamp'] ?? obj['time']);
    if (dateStr != null) out['date'] = dateStr;

    final txnType = out['txn_type'] as String;
    if (txnType == 'Buy') {
      out['from_asset'] = 'USD';
      out['from_amount'] = _normalizeAmount(
        obj['from_amount'] ?? obj['usd'] ?? obj['usd_spent'] ?? obj['usd_amount'],
      );
      out['to_asset'] = _normalizeSymbol(
        obj['to_asset'] ?? obj['asset'] ?? obj['token'] ?? obj['symbol'],
      );
      out['to_amount'] = _normalizeAmount(
        obj['to_amount'] ?? obj['amount'] ?? obj['received'],
      );
      out['fee_usd'] = _normalizeAmount(obj['fee_usd'] ?? obj['fee'] ?? obj['fees'] ?? 0.0);
      final toAsset = out['to_asset'] as String;
      if (toAsset.isEmpty || (out['to_amount'] as double) <= 0 || (out['from_amount'] as double) <= 0) {
        return null;
      }
    } else if (txnType == 'Sell') {
      out['from_asset'] = _normalizeSymbol(
        obj['from_asset'] ?? obj['asset'] ?? obj['token'] ?? obj['symbol'],
      );
      out['from_amount'] = _normalizeAmount(
        obj['from_amount'] ?? obj['amount'] ?? obj['sold'],
      );
      out['to_asset'] = 'USD';
      out['to_amount'] = _normalizeAmount(
        obj['to_amount'] ?? obj['usd'] ?? obj['usd_received'] ?? obj['usd_amount'],
      );
      out['fee_usd'] = _normalizeAmount(obj['fee_usd'] ?? obj['fee'] ?? obj['fees'] ?? 0.0);
      final fromAsset = out['from_asset'] as String;
      if (fromAsset.isEmpty || (out['from_amount'] as double) <= 0) return null;
    } else if (txnType == 'Swap') {
      out['from_asset'] = _normalizeSymbol(
        obj['from_asset'] ?? obj['from_token'] ?? obj['token'] ?? obj['symbol'],
      );
      out['from_amount'] = _normalizeAmount(
        obj['from_amount'] ?? obj['sent'] ?? obj['amount'],
      );
      out['to_asset'] = _normalizeSymbol(
        obj['to_asset'] ?? obj['to_token'] ?? obj['receive'],
      );
      out['to_amount'] = _normalizeAmount(
        obj['to_amount'] ?? obj['received'],
      );
      out['fee_usd'] = _normalizeAmount(obj['fee_usd'] ?? obj['fee'] ?? obj['fees'] ?? 0.0);
      final fromAsset = out['from_asset'] as String;
      final toAsset = out['to_asset'] as String;
      if (fromAsset.isEmpty ||
          toAsset.isEmpty ||
          (out['from_amount'] as double) <= 0 ||
          (out['to_amount'] as double) <= 0) {
        return null;
      }
    } else {
      // Spend
      out['from_asset'] = _normalizeSymbol(
        obj['from_asset'] ?? obj['asset'] ?? obj['token'] ?? obj['symbol'],
      );
      out['from_amount'] = _normalizeAmount(obj['from_amount'] ?? obj['amount']);
      out['to_asset'] = null;
      out['to_amount'] = 0.0;
      out['fee_usd'] = _normalizeAmount(obj['fee_usd'] ?? obj['fee'] ?? obj['fees'] ?? 0.0);
      final fromAsset = out['from_asset'] as String;
      if (fromAsset.isEmpty || (out['from_amount'] as double) <= 0) return null;
    }
    return out;
  }

  /// Pull the first JSON object/array out of model output (Python parity).
  static dynamic extractJsonObject(String raw) {
    var s = raw.trim();
    s = s.replaceFirst(RegExp(r'^```(?:json)?\s*', caseSensitive: false), '');
    s = s.replaceFirst(RegExp(r'\s*```$'), '');

    var start = s.indexOf('{');
    if (start == -1) start = s.indexOf('[');
    if (start == -1) {
      throw const FormatException('no JSON in model output');
    }
    final openCh = s[start];
    final closeCh = openCh == '{' ? '}' : ']';
    var depth = 0;
    var end = -1;
    for (var i = start; i < s.length; i++) {
      final ch = s[i];
      if (ch == openCh) {
        depth++;
      } else if (ch == closeCh) {
        depth--;
        if (depth == 0) {
          end = i;
          break;
        }
      }
    }
    if (end == -1) {
      throw const FormatException('unbalanced JSON in model output');
    }
    return jsonDecode(s.substring(start, end + 1));
  }

  static String _systemPrompt() {
    return 'You turn a free-text description and/or MULTIPLE screenshots of trade confirmations, '
        'exchange receipts, or notes into structured transactions for a cost-basis tracker.\n'
        'When MULTIPLE screenshots are provided, extract transactions from EVERY image — '
        'do not stop after the first. Combine all trades into one transactions array.\n'
        'txn_types allowed: Buy, Sell, Swap, Spend.\n'
        "- Buy: you spent USD to receive an asset -> from_asset='USD', from_amount=USD spent, to_asset=received token, to_amount=received qty\n"
        "- Sell: you sold an asset for USD -> from_asset=sold token, from_amount=qty sold, to_asset='USD', to_amount=USD received\n"
        '- Swap: you traded one asset for another -> from_asset=sent token, from_amount=qty sent, to_asset=received token, to_amount=qty received\n'
        '- Spend: you spent an asset with no re-ceipt -> from_asset=token, from_amount=qty spent, to_asset=null\n'
        'Return ONLY valid JSON: {"transactions":[{txn_type, from_asset, from_amount, to_asset, to_amount, fee_usd, notes, date}]}\n'
        'date format YYYY-MM-DD if determinable, else omit. Notes: short string. No markdown, no prose. Do not invent amounts or assets not in the text.';
  }

  /// Build OpenAI-style multimodal user content (text + zero or more images).
  /// Exposed for unit tests — call sites should prefer [parseTransactions].
  static List<Map<String, dynamic>> buildUserContent({
    required String text,
    List<AiParseImage> images = const [],
  }) {
    final userContent = <Map<String, dynamic>>[];
    final n = images.length;
    for (var i = 0; i < n; i++) {
      final img = images[i];
      if (img.bytes.isEmpty) continue;
      final mime = img.mime.trim().isEmpty ? 'image/png' : img.mime.trim();
      final b64 = base64Encode(img.bytes);
      userContent.add({
        'type': 'image_url',
        'image_url': {'url': 'data:$mime;base64,$b64'},
      });
      final label = img.name.trim().isEmpty ? 'image' : img.name.trim();
      userContent.add({
        'type': 'text',
        'text': 'Screenshot ${i + 1}/$n ($label): extract every trade/order visible here.',
      });
    }
    final trimmed = text.trim();
    if (trimmed.isNotEmpty) {
      userContent.add({
        'type': 'text',
        'text': 'Parse this text into transactions:\n\n$trimmed',
      });
    }
    if (n > 0) {
      userContent.add({
        'type': 'text',
        'text': n == 1
            ? 'Combine every trade from the screenshot (and text if any) into one transactions array.'
            : 'Combine EVERY trade from ALL $n screenshots (and text if any) into one transactions array. '
                'Do not skip any image.',
      });
    } else if (trimmed.isEmpty) {
      userContent.add({
        'type': 'text',
        'text': 'Parse this into transactions:\n\n',
      });
    }
    return userContent;
  }

  /// Call the vision/text model and return normalized transactions.
  ///
  /// Prefer [images]. Deprecated [imageBytes]/[imageMime] remain for compat:
  /// if [images] is empty and [imageBytes] is set, wraps into one [AiParseImage].
  Future<List<Map<String, dynamic>>> parseTransactions({
    required String text,
    List<AiParseImage> images = const [],
    @Deprecated('Use images') List<int>? imageBytes,
    @Deprecated('Use images') String? imageMime,
    required String baseUrl,
    required String apiKey,
    String? model,
  }) async {
    final trimmedBase = baseUrl.trim().replaceAll(RegExp(r'/+$'), '');
    if (trimmedBase.isEmpty) {
      throw const AiParseException(
        'AI base URL is not configured. Open Settings → AI Advisor and set the base URL.',
      );
    }
    final key = apiKey.trim();
    if (key.isEmpty) {
      throw const AiParseException('AI API key is not configured (Settings → AI Advisor).');
    }
    final useModel = (model == null || model.trim().isEmpty) ? '' : model.trim();
    if (useModel.isEmpty) {
      throw const AiParseException(
        'Parse / Vision model is not set. Open Settings → AI Advisor and set Parse / Vision model '
        '(text: upstage/solar-mini-4-5; screenshots: openai/gpt-4o-mini or meta-llama/llama-4-scout).',
      );
    }

    var resolved = images;
    if (resolved.isEmpty && imageBytes != null && imageBytes.isNotEmpty) {
      final mime = (imageMime == null || imageMime.trim().isEmpty) ? 'image/png' : imageMime.trim();
      resolved = [AiParseImage(bytes: imageBytes, mime: mime)];
    }
    final userContent = buildUserContent(text: text, images: resolved);

    final dio = Dio(
      BaseOptions(
        baseUrl: trimmedBase,
        connectTimeout: const Duration(seconds: 30),
        receiveTimeout: const Duration(seconds: 120),
        headers: <String, String>{
          'Content-Type': 'application/json',
          'Authorization': 'Bearer $key',
        },
      ),
    );

    late final Response<dynamic> response;
    try {
      response = await dio.post<dynamic>(
        '/chat/completions',
        data: <String, dynamic>{
          'model': useModel,
          'temperature': 0.2,
          'max_tokens': 8192,
          'messages': <Map<String, dynamic>>[
            {'role': 'system', 'content': _systemPrompt()},
            {'role': 'user', 'content': userContent},
          ],
        },
      );
    } on DioException catch (e) {
      final statusCode = e.response?.statusCode ?? 0;
      var errorMsg = '';
      final data = e.response?.data;
      if (data is Map) {
        errorMsg = '${data['error'] is Map ? (data['error'] as Map)['message'] : data['detail'] ?? data['message'] ?? ''}';
      }
      final detail = errorMsg.isNotEmpty ? errorMsg : (e.message ?? '');
      throw AiParseException('HTTP $statusCode: $detail'.trim());
    }

    final body = response.data;
    if (body is! Map) {
      throw const AiParseException('Unexpected AI response shape');
    }
    final choices = body['choices'];
    String raw = '';
    if (choices is List && choices.isNotEmpty && choices.first is Map) {
      final message = (choices.first as Map)['message'];
      if (message is Map && message['content'] != null) {
        raw = '${message['content']}';
      }
    }
    if (raw.trim().isEmpty) {
      throw const AiParseException('AI returned no assistant content');
    }

    late final dynamic parsed;
    try {
      parsed = extractJsonObject(raw);
    } catch (e) {
      throw AiParseException('Could not parse model output as JSON: $e');
    }

    final txList = parsed is Map ? parsed['transactions'] : parsed;
    if (txList is! List) {
      throw const AiParseException('Model did not return a transactions array');
    }

    final out = <Map<String, dynamic>>[];
    for (final item in txList) {
      if (item is! Map) continue;
      final map = Map<String, dynamic>.from(item);
      final t = normalizeTxn(map);
      if (t != null) out.add(t);
    }
    return out;
  }
}
