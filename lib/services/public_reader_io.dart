import 'dart:io';
import 'package:http/http.dart' as http;
import 'package:http/io_client.dart';

// Pin the connection to the public IP we checked. TLS still verifies the URL host.
http.Client publicClient() {
  final client = HttpClient()
    ..findProxy = ((_) => 'DIRECT')
    ..connectionTimeout = const Duration(seconds: 6)
    ..connectionFactory = (uri, _, _) async {
      if (uri.scheme != 'https' || uri.port != 443 || uri.userInfo.isNotEmpty) {
        throw const SocketException('Only public HTTPS pages are supported.');
      }
      final addresses = await InternetAddress.lookup(uri.host);
      for (final address in addresses) {
        if (_public(address)) {
          final task = await Socket.startConnect(address, 443);
          return ConnectionTask.fromSocket(
            task.socket.then(
              (socket) => SecureSocket.secure(socket, host: uri.host),
            ),
            task.cancel,
          );
        }
      }
      throw const SocketException('No public address.');
    };
  return IOClient(client);
}

bool _public(InternetAddress address) {
  final b = address.rawAddress;
  if (b.length == 16) {
    // Global unicast only. Exclude transition, documentation and special ranges.
    return (b[0] & 0xe0) == 0x20 &&
        !(b[0] == 0x20 &&
            (b[1] == 2 ||
                (b[1] == 1 && (b[2] < 2 || (b[2] == 13 && b[3] == 184))))) &&
        !(b[0] == 0x3f && b[1] == 0xff);
  }
  return b[0] != 0 &&
      b[0] != 10 &&
      b[0] != 127 &&
      b[0] < 224 &&
      !(b[0] == 100 && b[1] >= 64 && b[1] <= 127) &&
      !(b[0] == 169 && b[1] == 254) &&
      !(b[0] == 172 && b[1] >= 16 && b[1] <= 31) &&
      !(b[0] == 192 && [0, 88, 168].contains(b[1])) &&
      !(b[0] == 198 && [18, 19, 51].contains(b[1])) &&
      !(b[0] == 203 && b[1] == 0 && b[2] == 113);
}
