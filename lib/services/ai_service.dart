import 'dart:async';

import 'package:dio/dio.dart';

/// Thrown when AI chat is misconfigured or the request fails.
class AiServiceException implements Exception {
  const AiServiceException(this.message);
  final String message;

  @override
  String toString() => 'AiServiceException: $message';
}

/// OpenAI-compatible chat client used by the advisor screen.
class AiChatService {
  AiChatService({required this.baseUrl, required this.apiKey, required this.model, this.disableThinking = false});

  /// Full base URL including /v1 if applicable; empty means "not configured".
  final String baseUrl;
  final String apiKey;

  /// Model id passed to the chat/completions endpoint.
  final String model;

  /// If true, sets `chat_template_kwargs: {enable_thinking: false}` so Qwen-style
  /// thinking models skip reasoning tokens and respond faster. Default: false.
  final bool disableThinking;

  bool get isConfigured => baseUrl.trim().isNotEmpty && model.trim().isNotEmpty;

  /// Sends [question] with prior conversation turns ([history] as
  /// {role: user|assistant, content: ...}) and returns assistant text.
  ///
  /// When [systemPrompt] is non-null/non-empty it is prepended as a system
  /// message. Free-tier Nous models (`:free` in the model id) get body
  /// `tags: ['user=tablesalt']`.
  Future<String> ask(
    String question,
    List<Map<String, String>> history, {
    String? systemPrompt,
  }) async {
    if (baseUrl.trim().isEmpty || model.trim().isEmpty) {
      throw const AiServiceException(
        'AI advisor is not configured. Open Settings → AI Advisor and set the base URL and model.',
      );
    }

    final dio = Dio(
      BaseOptions(
        baseUrl: baseUrl,
        connectTimeout: const Duration(seconds: 30),
        receiveTimeout: const Duration(seconds: 120),
        headers: <String, String>{
          'Content-Type': 'application/json',
          if (apiKey.trim().isNotEmpty) 'Authorization': 'Bearer ${apiKey.trim()}',
        },
      ),
    );

    final messages = <Map<String, String>>[
      if (systemPrompt != null && systemPrompt.trim().isNotEmpty)
        {'role': 'system', 'content': systemPrompt},
      ...history,
      {'role': 'user', 'content': question},
    ];

    final freeTier = model.contains(':free');

    try {
      final response = await dio.post<dynamic>(
        '/chat/completions',
        data: <String, dynamic>{
          'model': model.trim(),
          'messages': messages,
          if (disableThinking) 'chat_template_kwargs': <String, dynamic>{'enable_thinking': false},
          if (freeTier) 'tags': <String>['user=tablesalt'],
        },
      );
      final body = response.data;
      if (body is! Map) {
        throw const AiServiceException('Unexpected AI response shape');
      }
      final choices = body['choices'];
      if (choices is List && choices.isNotEmpty && choices.first is Map) {
        final message = (choices.first as Map)['message'];
        if (message is Map && message['content'] != null) return '${message['content']}';
      }
      throw const AiServiceException('AI returned no assistant content');
    } on DioException catch (e, stackTrace) {
      // Extract detailed error info: status code + server's error message body
      final statusCode = e.response?.statusCode ?? 0;
      String errorMsg = '';
      
      if (e.response?.data != null && e.response!.data is Map) {
        try {
          final dataMap = e.response!.data as Map;
          // Common patterns: {"error":{"message":"..."}}, {"detail":"..."}, {"message":"..."}
          errorMsg = '${dataMap['error']?['message'] ?? dataMap['detail'] ?? dataMap['message'] ?? ''}';
        } catch (_) {}
      }
      
      final detailedMsg = 'HTTP $statusCode: ${errorMsg.isNotEmpty ? errorMsg : e.message}'.trim();
      throw AiServiceException(detailedMsg);
    } on AiServiceException {
      rethrow;
    } catch (e) {
      throw AiServiceException('AI request failed: $e');
    }
  }
}