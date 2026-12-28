import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import 'email_sender.dart';

/// Dispatches print alerts to configured webhooks (Discord, Slack, ntfy, custom JSON)
/// and optional SMTP email.
class AlertDispatcher {
  static Future<void> sendWebhook({
    required String url,
    required String title,
    required String body,
    String event = 'status',
    String printerName = '',
  }) async {
    final trimmed = url.trim();
    if (trimmed.isEmpty) return;
    final formatted = '**$title**\n$body';
    final res = await http
        .post(
          Uri.parse(trimmed),
          headers: {'Content-Type': 'application/json'},
          body: jsonEncode({
            'content': formatted, // Discord
            'text': '$title\n$body', // Slack / Teams / generic
            'title': title,
            'message': body,
            'event': event,
            'printer': printerName,
            'timestamp': DateTime.now().toIso8601String(),
          }),
        )
        .timeout(const Duration(seconds: 8));
    if (res.statusCode >= 300) {
      throw Exception('Webhook returned HTTP ${res.statusCode}');
    }
  }

  static Future<void> sendEmail({
    required String host,
    required int port,
    required String username,
    required String password,
    required String toAddress,
    required String title,
    required String body,
  }) async {
    if (host.trim().isEmpty || toAddress.trim().isEmpty) return;
    await sendSmtpEmail(
      host: host.trim(),
      port: port,
      username: username.trim(),
      password: password,
      toAddress: toAddress.trim(),
      subject: '[RoamForge] $title',
      body: body,
    );
  }

  static Future<void> dispatchAll({
    required String title,
    required String body,
    String event = 'status',
    String printerName = '',
    String webhookUrl = '',
    bool emailEnabled = false,
    String smtpHost = '',
    int smtpPort = 465,
    String smtpUser = '',
    String smtpPass = '',
    String emailTo = '',
  }) async {
    if (webhookUrl.trim().isNotEmpty) {
      try {
        await sendWebhook(
          url: webhookUrl,
          title: title,
          body: body,
          event: event,
          printerName: printerName,
        );
      } catch (e) {
        debugPrint('Webhook alert failed: $e');
      }
    }
    if (emailEnabled && smtpHost.trim().isNotEmpty && emailTo.trim().isNotEmpty) {
      try {
        await sendEmail(
          host: smtpHost,
          port: smtpPort,
          username: smtpUser,
          password: smtpPass,
          toAddress: emailTo,
          title: title,
          body: body,
        );
      } catch (e) {
        debugPrint('Email alert failed: $e');
      }
    }
  }
}
