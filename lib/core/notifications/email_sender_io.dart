import 'dart:async';
import 'dart:convert';
import 'dart:io';

/// Minimal SMTP client (implicit TLS on port 465, STARTTLS on port 587/other)
/// using only `dart:io` so no extra native dependencies are needed.
Future<void> sendSmtpEmail({
  required String host,
  required int port,
  required String username,
  required String password,
  required String toAddress,
  required String subject,
  required String body,
}) async {
  final useImplicitTls = port == 465;
  Socket socket = useImplicitTls
      ? await SecureSocket.connect(host, port, timeout: const Duration(seconds: 10))
      : await Socket.connect(host, port, timeout: const Duration(seconds: 10));

  final lines = StreamIterator<String>(
    socket.cast<List<int>>().transform(utf8.decoder).transform(const LineSplitter()),
  );

  Future<String> readReply() async {
    final buf = StringBuffer();
    while (await lines.moveNext().timeout(const Duration(seconds: 10))) {
      final line = lines.current;
      buf.writeln(line);
      // Multi-line SMTP replies have '-' at index 3; final line has ' '.
      if (line.length >= 4 && line[3] == ' ') break;
      if (line.length < 4) break;
    }
    final text = buf.toString().trim();
    if (text.isNotEmpty && (text.startsWith('4') || text.startsWith('5'))) {
      throw Exception('SMTP error: $text');
    }
    return text;
  }

  Future<String> cmd(String c) async {
    socket.write('$c\r\n');
    await socket.flush();
    return readReply();
  }

  try {
    await readReply(); // Server greeting
    await cmd('EHLO roamforge.local');

    if (!useImplicitTls && port == 587) {
      await cmd('STARTTLS');
      socket = await SecureSocket.secure(socket, host: host);
      await lines.cancel();
      final tlsLines = StreamIterator<String>(
        socket.cast<List<int>>().transform(utf8.decoder).transform(const LineSplitter()),
      );
      Future<String> readTlsReply() async {
        final buf = StringBuffer();
        while (await tlsLines.moveNext().timeout(const Duration(seconds: 10))) {
          final line = tlsLines.current;
          buf.writeln(line);
          if (line.length >= 4 && line[3] == ' ') break;
          if (line.length < 4) break;
        }
        final text = buf.toString().trim();
        if (text.isNotEmpty && (text.startsWith('4') || text.startsWith('5'))) {
          throw Exception('SMTP error: $text');
        }
        return text;
      }

      Future<String> tlsCmd(String c) async {
        socket.write('$c\r\n');
        await socket.flush();
        return readTlsReply();
      }

      await tlsCmd('EHLO roamforge.local');
      if (username.isNotEmpty && password.isNotEmpty) {
        await tlsCmd('AUTH LOGIN');
        await tlsCmd(base64Encode(utf8.encode(username)));
        await tlsCmd(base64Encode(utf8.encode(password)));
      }
      final fromAddr = username.contains('@') ? username : toAddress;
      await tlsCmd('MAIL FROM:<$fromAddr>');
      await tlsCmd('RCPT TO:<$toAddress>');
      await tlsCmd('DATA');
      socket.write(
        'From: RoamForge <$fromAddr>\r\n'
        'To: <$toAddress>\r\n'
        'Subject: $subject\r\n'
        'Content-Type: text/plain; charset=utf-8\r\n'
        '\r\n'
        '$body\r\n.\r\n',
      );
      await socket.flush();
      await readTlsReply();
      await tlsCmd('QUIT');
      await tlsLines.cancel();
      return;
    }

    if (username.isNotEmpty && password.isNotEmpty) {
      await cmd('AUTH LOGIN');
      await cmd(base64Encode(utf8.encode(username)));
      await cmd(base64Encode(utf8.encode(password)));
    }
    final fromAddr = username.contains('@') ? username : toAddress;
    await cmd('MAIL FROM:<$fromAddr>');
    await cmd('RCPT TO:<$toAddress>');
    await cmd('DATA');
    socket.write(
      'From: RoamForge <$fromAddr>\r\n'
      'To: <$toAddress>\r\n'
      'Subject: $subject\r\n'
      'Content-Type: text/plain; charset=utf-8\r\n'
      '\r\n'
      '$body\r\n.\r\n',
    );
    await socket.flush();
    await readReply();
    await cmd('QUIT');
  } finally {
    await lines.cancel();
    socket.destroy();
  }
}
