Future<void> sendSmtpEmail({
  required String host,
  required int port,
  required String username,
  required String password,
  required String toAddress,
  required String subject,
  required String body,
}) async {
  throw UnsupportedError(
    'Direct SMTP is not supported in the browser. Use a Webhook URL instead, or run alerts from the desktop/Android app.',
  );
}
