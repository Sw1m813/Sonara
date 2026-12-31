// Copyright (c) 2026 Sw1m813
// SPDX-License-Identifier: GPL-3.0-or-later

import '../extensions/room_acoustics_controller.dart';

Map<String, Object?> iosRoomState(RoomAcousticsController room) => {
  'enabled': room.experimentalEnabled && room.roomAcousticsEnabled,
  'automatic': room.autoSenseEnabled,
  'external': room.headphoneDetected,
  'bypassed': room.abBypassPreview,
  'calibrated': room.activeRoom?.hasMeasuredCalibration ?? false,
  'active': room.activeRoom?.id ?? '',
  'rooms': [
    for (final profile in room.rooms) {'id': profile.id, 'name': profile.name},
  ],
  'phase': room.calibrationPhase,
  'point': room.currentPointIndex,
  'points': room.totalPoints,
  'error': room.lastCalibrationError ?? '',
};

Future<void> iosRoomCommand(
  RoomAcousticsController room,
  String method,
  Object? value,
) async {
  switch (method) {
    case 'room.route':
      await room.iosEnvironmentChanged();
    case 'room.cancel':
      await room.cancelCalibration();
    case 'room.next':
      room.advanceIOSPoint();
    case 'room.enable':
      if (value == true) await room.setExperimentalEnabled(true);
      await room.setRoomAcousticsEnabled(value == true);
    default:
      if (!room.roomAcousticsEnabled || room.calibrating || room.sensingMusic) {
        return;
      }
      switch (method) {
        case 'room.select':
          await room.selectRoom(value as String);
        case 'room.automatic':
          await room.setIOSAutomatic(value == true);
        case 'room.bypass':
          await room.setAbBypassPreview(value == true);
        case 'room.music':
          await room.runMusicSensing();
        case 'room.sweep':
          await room.runLocalSweepCalibration(points: value == 3 ? 3 : 1);
        case 'room.clear':
          await room.clearActiveCalibration();
      }
  }
}
