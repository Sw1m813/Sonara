import 'package:flutter_test/flutter_test.dart';
import 'package:sonara/state.dart';
import 'package:ypm_extensions_core/ypm_extensions_core.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('beacons refresh timestamps without repainting unchanged peers', () {
    final app = AppState();
    addTearDown(app.dispose);
    final connect = app.connect;
    var changes = 0;
    connect.addListener(() => changes++);
    DiscoveredPeer peer(int seen, {int port = 1234}) => DiscoveredPeer(
      deviceId: 'desk',
      deviceName: 'Desktop',
      host: '127.0.0.1',
      port: port,
      fingerprintSha256: 'a' * 64,
      protocolVersion: 1,
      lastSeenMs: seen,
    );
    connect.updateDiscoveredPeers([peer(1)]);
    connect.updateDiscoveredPeers([peer(2)]);
    expect(connect.discoveredPeers.single.lastSeenMs, 2);
    expect(changes, 1);
    connect.updateDiscoveredPeers([peer(3, port: 4321)]);
    expect(changes, 2);
    connect.updateDiscoveredPeers([]);
    expect(changes, 3);
    expect(connect.onlineDeviceIds, isEmpty);
  });
}
