// Copyright (c) 2026 Sw1m813
// SPDX-License-Identifier: GPL-3.0-or-later

/// Current Connect wire protocol version negotiated during handshake.
const int ypmConnectProtocolVersion = 1;

/// mDNS service type advertised by Connect-enabled players on the LAN.
const String ypmConnectMdnsServiceType = '_ypmconnect._tcp';

/// Optional capabilities advertised by each peer during session handshake.
enum ConnectCapability {
  /// Supports L1 direct plugin-source playback handoff.
  pluginDirect,

  /// Supports L2 cross-source search fallback matching.
  crossSourceSearch,

  /// Supports L3 raw HTTP Range streaming for local tracks.
  l3Stream,

  /// Supports read-only `/artwork/:trackId` proxy endpoint.
  artworkProxy,

  /// Supports read-only `/lyrics/:trackId` proxy endpoint.
  lyricsProxy,

  /// Supports remote volume control events.
  remoteVolume,
}
