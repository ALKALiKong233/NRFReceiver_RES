import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

/// Callback fired when a client publishes to any topic.
typedef PublishCallback = void Function(String topic, Uint8List payload);

/// Minimal MQTT v3.1.1 broker.
///
/// Supports QoS 0 only. Handles CONNECT, PUBLISH, SUBSCRIBE (with # and +
/// wildcards), PINGREQ, and DISCONNECT. All data is forwarded in-process via
/// [addPublishListener] and optionally relayed to other subscribed clients.
class MqttBroker {
  ServerSocket? _server;
  final List<_MqttClient> _clients = [];
  final List<PublishCallback> _publishListeners = [];
  int _port = 1883;

  int get port => _port;
  bool get isRunning => _server != null;

  Future<void> start({int port = 1883}) async {
    if (_server != null) return;
    _port = port;
    _server = await ServerSocket.bind(InternetAddress.anyIPv4, port,
        shared: false);
    _server!.listen(_handleClient, onError: (_) {});
  }

  Future<void> stop() async {
    for (final c in List.of(_clients)) {
      c.socket.destroy();
    }
    _clients.clear();
    await _server?.close();
    _server = null;
  }

  void addPublishListener(PublishCallback cb) => _publishListeners.add(cb);
  void removePublishListener(PublishCallback cb) => _publishListeners.remove(cb);

  // ── Internal ──────────────────────────────────────────────────────────────

  void _handleClient(Socket socket) {
    final client = _MqttClient(socket);
    _clients.add(client);

    final List<int> buf = [];

    socket.listen(
      (data) {
        buf.addAll(data);
        _processBuffer(client, buf);
      },
      onDone: () => _clients.remove(client),
      onError: (_) {
        _clients.remove(client);
        socket.destroy();
      },
      cancelOnError: true,
    );
  }

  void _processBuffer(_MqttClient client, List<int> buf) {
    while (true) {
      if (buf.length < 2) return;

      // Decode remaining-length field (variable 1-4 bytes starting at buf[1])
      int multiplier = 1;
      int remLen = 0;
      int ri = 1;
      int encodedByte;
      do {
        if (ri >= buf.length) return; // not enough data yet
        encodedByte = buf[ri];
        remLen += (encodedByte & 0x7F) * multiplier;
        multiplier *= 128;
        ri++;
        if (multiplier > 128 * 128 * 128) return; // malformed
      } while ((encodedByte & 0x80) != 0);

      final int totalLen = ri + remLen;
      if (buf.length < totalLen) return; // wait for more data

      final packet = Uint8List.fromList(buf.sublist(0, totalLen));
      buf.removeRange(0, totalLen);

      _handlePacket(client, packet, ri /* dataStart */);
    }
  }

  void _handlePacket(_MqttClient client, Uint8List packet, int dataStart) {
    final int type = (packet[0] >> 4) & 0x0F;
    final int flags = packet[0] & 0x0F;
    final Uint8List data =
        dataStart < packet.length ? packet.sublist(dataStart) : Uint8List(0);

    switch (type) {
      case 1: // CONNECT
        // CONNACK: session-present=0, return-code=0 (accepted)
        client.socket.add(const [0x20, 0x02, 0x00, 0x00]);
        break;

      case 3: // PUBLISH
        final int qos = (flags >> 1) & 0x03;
        _handlePublish(client, data, qos);
        break;

      case 8: // SUBSCRIBE
        _handleSubscribe(client, data);
        break;

      case 12: // PINGREQ
        client.socket.add(const [0xD0, 0x00]); // PINGRESP
        break;

      case 14: // DISCONNECT
        _clients.remove(client);
        client.socket.destroy();
        break;
    }
  }

  void _handlePublish(_MqttClient client, Uint8List data, int qos) {
    if (data.length < 2) return;
    final int topicLen = (data[0] << 8) | data[1];
    if (data.length < 2 + topicLen) return;

    final String topic =
        String.fromCharCodes(data.sublist(2, 2 + topicLen));
    int payloadStart = 2 + topicLen;
    if (qos > 0) payloadStart += 2; // skip 2-byte packet identifier
    if (payloadStart > data.length) return;

    final Uint8List payload = data.sublist(payloadStart);

    // Notify in-process listeners
    for (final cb in List.of(_publishListeners)) {
      cb(topic, payload);
    }

    // Relay to other subscribed clients
    for (final c in List.of(_clients)) {
      if (c != client && c.subscribes(topic)) {
        _relayPublish(c, topic, payload);
      }
    }
  }

  void _handleSubscribe(_MqttClient client, Uint8List data) {
    if (data.length < 2) return;
    final int packetId = (data[0] << 8) | data[1];
    int pos = 2;
    final List<int> returnCodes = [];

    while (pos + 2 < data.length) {
      final int topicLen = (data[pos] << 8) | data[pos + 1];
      pos += 2;
      if (pos + topicLen + 1 > data.length) break;
      final String topic =
          String.fromCharCodes(data.sublist(pos, pos + topicLen));
      pos += topicLen;
      pos++; // skip requested QoS byte
      client.subscriptions.add(topic);
      returnCodes.add(0); // grant QoS 0
    }

    // SUBACK
    final List<int> suback = [
      0x90,
      2 + returnCodes.length,
      packetId >> 8,
      packetId & 0xFF,
      ...returnCodes,
    ];
    client.socket.add(suback);
  }

  void _relayPublish(_MqttClient client, String topic, List<int> payload) {
    final List<int> topicBytes = topic.codeUnits;
    // Remaining length = 2 (topic len MSB+LSB) + topicLen + payloadLen
    int remLen = 2 + topicBytes.length + payload.length;

    final List<int> packet = [0x30]; // PUBLISH, QoS 0, no dup, no retain
    // Encode remaining length
    int rl = remLen;
    do {
      int enc = rl % 128;
      rl ~/= 128;
      if (rl > 0) enc |= 0x80;
      packet.add(enc);
    } while (rl > 0);

    packet.add(topicBytes.length >> 8);
    packet.add(topicBytes.length & 0xFF);
    packet.addAll(topicBytes);
    packet.addAll(payload);
    client.socket.add(packet);
  }
}

class _MqttClient {
  final Socket socket;
  final Set<String> subscriptions = {};

  _MqttClient(this.socket);

  bool subscribes(String topic) {
    for (final filter in subscriptions) {
      if (_matches(filter, topic)) return true;
    }
    return false;
  }

  static bool _matches(String filter, String topic) {
    if (filter == topic) return true;
    // '#' wildcard — matches this level and all sub-levels
    if (filter.endsWith('#')) {
      final prefix = filter.substring(0, filter.length - 1);
      return topic.startsWith(prefix) || prefix == '$topic/';
    }
    // '+' single-level wildcard
    final fp = filter.split('/');
    final tp = topic.split('/');
    if (fp.length != tp.length) return false;
    for (int i = 0; i < fp.length; i++) {
      if (fp[i] != '+' && fp[i] != tp[i]) return false;
    }
    return true;
  }
}

/// Helper: returns the first non-loopback IPv4 address of this device,
/// or null if none can be found.
Future<String?> getLocalIpAddress() async {
  try {
    final interfaces = await NetworkInterface.list(
      type: InternetAddressType.IPv4,
      includeLinkLocal: false,
    );
    for (final iface in interfaces) {
      for (final addr in iface.addresses) {
        if (!addr.isLoopback) return addr.address;
      }
    }
  } catch (_) {}
  return null;
}
