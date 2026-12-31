// Copyright (c) 2026 Sw1m813
// SPDX-License-Identifier: GPL-3.0-or-later

import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:prism_ui/liquid_glass.dart' show LiquidGlassSiblings;
import 'package:ypm_extensions_core/ypm_extensions_core.dart';

import '../l10n/l10n.dart';
import '../state.dart';
import '../theme.dart';
import '../ui/dialog.dart';
import '../ui/misc.dart' show showToast;
import '../ui/toggle.dart';
import 'audio_pro_ui.dart' show SignalPathCompactCard;
import 'ext_settings_widgets.dart';
import 'room_acoustics_controller.dart';

ExtStrings _extStrings() => ExtStrings.of(currentLocale.languageCode);

String _roomError(ExtStrings s, String code) => switch (code) {
  'no_music_signal' => s.roomHomePodErrNoMusic,
  'low_coherence' => s.roomHomePodErrLowCoherence,
  'clipped' => s.roomWizardErrClipped,
  'low_snr' => s.roomWizardErrLowSnr,
  'permission_denied' => s.roomWizardErrPermission,
  'speaker_required' => L.roomSpeakerRequired,
  _ => L.roomMicFailed,
};

class _MacInputSelector extends StatelessWidget {
  const _MacInputSelector(this.ra);
  final RoomAcousticsController ra;

  @override
  Widget build(BuildContext context) {
    final s = _extStrings();
    final device = ra.macInputId;
    final missing = device.isNotEmpty && !ra.macInputs.containsKey(device);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        ExtSettingRow(
          label: L.roomMicInput,
          trailing: ExtActionChip(
            label: s.audioRefreshDevices,
            onTap: ra.refreshMacInputs,
          ),
        ),
        LiquidGlassSiblings(
          child: Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [
              for (final entry in {
                '': s.audioSystemDefaultDevice,
                ...ra.macInputs,
              }.entries)
                ExtActionChip(
                  key: ValueKey('room-input-${entry.key}'),
                  label: entry.value,
                  active: entry.key == device,
                  onTap: () => ra.selectMacInput(entry.key),
                ),
            ],
          ),
        ),
        const SizedBox(height: 8),
        tx(L.roomMicHint, 12, w: w500, c: P.muted, lines: 5),
        if (missing || ra.micProbe.error == 'permission_denied')
          tx(_roomError(s, ra.micProbe.error), 12, w: w600, c: P.ink, lines: 4),
        const SizedBox(height: 12),
      ],
    );
  }
}

/// Crisp vector flask/lab icon for the Experimental settings tab, matching
/// [ThemeGlyph] and [ConnectGlyph] and inheriting dynamic theme foreground colors.
class ExperimentalGlyph extends StatelessWidget {
  const ExperimentalGlyph({super.key, this.size = 18, this.color});

  final double size;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    return CustomPaint(
      size: Size.square(size),
      painter: _ExperimentalGlyphPainter(color ?? P.ink),
    );
  }
}

class _ExperimentalGlyphPainter extends CustomPainter {
  const _ExperimentalGlyphPainter(this.color);
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final s = size.width / 24.0;
    final stroke = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.0 * s
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;

    // Top rim
    canvas.drawLine(
      Offset(8.5 * s, 3.5 * s),
      Offset(15.5 * s, 3.5 * s),
      stroke,
    );
    // Flask body
    final path = Path()
      ..moveTo(10 * s, 3.5 * s)
      ..lineTo(10 * s, 9.2 * s)
      ..lineTo(4.8 * s, 18.2 * s)
      ..quadraticBezierTo(4.0 * s, 19.8 * s, 5.8 * s, 20.3 * s)
      ..lineTo(18.2 * s, 20.3 * s)
      ..quadraticBezierTo(20.0 * s, 19.8 * s, 19.2 * s, 18.2 * s)
      ..lineTo(14 * s, 9.2 * s)
      ..lineTo(14 * s, 3.5 * s);
    canvas.drawPath(path, stroke);

    // Liquid level line + subtle bubble
    canvas.drawLine(
      Offset(7.5 * s, 15.2 * s),
      Offset(16.5 * s, 15.2 * s),
      stroke,
    );
    final fill = Paint()..color = color;
    canvas.drawCircle(Offset(13.2 * s, 17.5 * s), 1.1 * s, fill);
  }

  @override
  bool shouldRepaint(_ExperimentalGlyphPainter old) => old.color != color;
}

/// Experimental Settings Tab (Desktop): master Experimental gate, deferred TV
/// status notice, and full Room Acoustics calibration & tuning experience.
/// Every surface, control, typography style, and chart automatically adapts to
/// Settings → Appearance (theme, accent, fonts, corner radius, background, Liquid Glass).
class ExperimentalSettingsSection extends StatefulWidget {
  const ExperimentalSettingsSection({super.key, required this.app});

  final AppState app;

  @override
  State<ExperimentalSettingsSection> createState() =>
      _ExperimentalSettingsSectionState();
}

class _ExperimentalSettingsSectionState
    extends State<ExperimentalSettingsSection> {
  bool _showAdvancedPeq = false;

  @override
  void initState() {
    super.initState();
    final ra = widget.app.roomAcoustics;
    if (ra.experimentalEnabled && ra.isMac) unawaited(ra.refreshMacInputs());
  }

  String _toneLabel(ExtStrings s, RoomTonePreference pref) => switch (pref) {
    RoomTonePreference.natural => s.roomToneNatural,
    RoomTonePreference.vocal => s.roomToneVocal,
    RoomTonePreference.cinema => s.roomToneCinema,
    RoomTonePreference.night => s.roomToneNight,
  };

  String _placementLabel(ExtStrings s, SpeakerPlacement p) => switch (p) {
    SpeakerPlacement.freeStanding => s.roomPlacementFree,
    SpeakerPlacement.nearWall => s.roomPlacementWall,
    SpeakerPlacement.corner => s.roomPlacementCorner,
    SpeakerPlacement.tvBuiltIn => s.roomPlacementTv,
    SpeakerPlacement.unknown => s.roomPlacementUnknown,
  };

  (String, Color) _statusBadge(ExtStrings s, RoomAcousticsStatus status) =>
      switch (status) {
        RoomAcousticsStatus.active => (s.roomStatusActive, accent),
        RoomAcousticsStatus.bypassedBitPerfect => (
          s.roomStatusBypassBitPerfect,
          const Color(0xFF4F8CFF),
        ),
        RoomAcousticsStatus.bypassedHeadphones => (
          s.roomStatusBypassHeadphones,
          const Color(0xFFFFB020),
        ),
        RoomAcousticsStatus.bypassedAb => (
          s.roomStatusBypassAb,
          const Color(0xFFFFB020),
        ),
        RoomAcousticsStatus.disabled => (s.roomStatusDisabled, P.muted),
      };

  void _openRoomNameDialog(
    BuildContext context, {
    String? roomId,
    String initialName = '',
  }) {
    final s = _extStrings();
    final ctrl = TextEditingController(text: initialName);
    final focus = FocusNode();
    showDialogCard(
      context,
      title: roomId == null ? s.roomAddButton : s.roomRenameButton,
      width: 420,
      onClose: () {
        ctrl.dispose();
        focus.dispose();
      },
      body: (close) {
        void submit() {
          final text = ctrl.text.trim();
          if (text.isEmpty) return;
          if (roomId == null) {
            unawaited(widget.app.roomAcoustics.addRoom(text));
          } else {
            unawaited(widget.app.roomAcoustics.renameRoom(roomId, text));
          }
          close();
        }

        return Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            ExtGlassPanel(
              width: double.infinity,
              radius: 12,
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
              fallbackColor: P.raised,
              fallbackSide: BorderSide(color: P.line),
              child: EditableText(
                controller: ctrl,
                focusNode: focus,
                autofocus: true,
                style: ts(14, w: w500, c: P.ink),
                cursorColor: accent,
                backgroundCursorColor: P.muted,
                maxLines: 1,
                onSubmitted: (_) => submit(),
              ),
            ),
            const SizedBox(height: 8),
            tx(s.roomNameFieldHint, 12, w: w500, c: P.muted),
            const SizedBox(height: 18),
            Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                LiquidGlassSiblings(
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      ExtActionChip(label: s.actionCancel, onTap: close),
                      const SizedBox(width: 8),
                      ExtActionChip(
                        label: s.actionSave,
                        active: true,
                        onTap: submit,
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ],
        );
      },
    );
  }

  void _openCalibrationWizard(BuildContext context) {
    final ra = widget.app.roomAcoustics;
    if (ra.sensingMusic || ra.calibrating) return;
    ra.setWizardOpen(true);
    if (ra.isMac) {
      unawaited(ra.refreshMacInputs());
    } else {
      unawaited(ra.probeMicrophone());
    }
    showDialogCard(
      context,
      title: ra.isMac ? L.roomSweepTitle : _extStrings().roomWizardTitle,
      width: 540,
      onClose: () {
        ra.setWizardOpen(false);
      },
      body: (close) => SingleChildScrollView(
        child: _RoomCalibrationWizardBody(app: widget.app, close: close),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final app = widget.app;
    final ra = app.roomAcoustics;
    final pro = app.audioPro;
    final s = _extStrings();

    return ListenableBuilder(
      listenable: Listenable.merge([ra, pro, app]),
      builder: (context, _) {
        final expOn = ra.experimentalEnabled;
        final room = ra.activeRoom;
        final (statusText, statusColor) = _statusBadge(s, ra.status);

        final overviewCard = ExtSectionCard(
          title: s.experimentalSectionTitle,
          trailing: _StatusPill(
            label: s.experimentalBadgePreview,
            dotColor: expOn ? accent : P.muted,
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              ExtSettingRow(
                label: s.experimentalMasterLabel,
                hint: s.experimentalMasterHint,
                trailing: Toggle(
                  value: expOn,
                  compact: true,
                  onChanged: (v) async {
                    await ra.setExperimentalEnabled(v);
                    if (v && ra.isMac) await ra.refreshMacInputs();
                  },
                ),
              ),
              const ExtDivider(),
              ExtSettingRow(
                label: s.experimentalTvDeferredLabel,
                hint: s.experimentalTvDeferredHint,
                trailing: _StatusPill(
                  label: s.experimentalBadgeDeferred,
                  dotColor: P.muted,
                ),
              ),
              if (!expOn) ...[
                const ExtDivider(),
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 14),
                  child: ExtGlassPanel(
                    width: double.infinity,
                    radius: 12,
                    padding: const EdgeInsets.all(14),
                    fallbackColor: P.raised,
                    fallbackSide: BorderSide(color: P.line),
                    child: tx(
                      s.experimentalEnablePrompt,
                      13,
                      w: w500,
                      c: P.muted,
                      lines: 3,
                    ),
                  ),
                ),
              ],
            ],
          ),
        );

        if (!expOn || room == null) {
          return ExtTwoColumnLayout(
            left: [overviewCard],
            right: [SignalPathCompactCard(app: app)],
          );
        }

        final roomPeq = ra.previewRoomPeq;
        final loudnessBands = ra.currentLoudnessBands;
        final grid = roomLogFrequencyGrid(points: 64);
        final effectiveRoomCurve = evaluateBandsCurveDb(
          roomPeq.bands,
          frequencies: grid,
        );
        final totalWithLoudnessCurve = room.adaptiveLoudnessEnabled
            ? evaluateBandsCurveDb([
                ...roomPeq.bands,
                ...loudnessBands,
              ], frequencies: grid)
            : effectiveRoomCurve;
        final measuredCurve =
            room.metadata?.measuredCurveDb ?? const <double>[];
        final headroomDb = ra.currentHeadroomDb;

        // Left column: Experimental gate + Room Profiles + Sound Shaping
        final roomProfileCard = ExtSectionCard(
          title: s.roomSectionTitle,
          trailing: LiquidGlassSiblings(
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (ra.roomAcousticsEnabled) ...[
                  ExtActionChip(
                    label: ra.abBypassPreview
                        ? s.roomAbOriginal
                        : s.roomAbCalibrated,
                    active: !ra.abBypassPreview,
                    onTap: () => ra.toggleAbBypassPreview(),
                  ),
                  const SizedBox(width: 6),
                ],
                ExtActionChip(
                  label: room.hasMeasuredCalibration
                      ? s.roomRecalibrate
                      : ra.isMac
                      ? L.roomSweepButton
                      : s.roomStartCalibration,
                  active: true,
                  onTap: () => _openCalibrationWizard(context),
                ),
              ],
            ),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              ExtSettingRow(
                label: s.roomEnableLabel,
                hint: s.roomEnableHint,
                trailing: Toggle(
                  value: ra.roomAcousticsEnabled,
                  compact: true,
                  onChanged: (v) => ra.setRoomAcousticsEnabled(v),
                ),
              ),
              Padding(
                padding: const EdgeInsets.only(bottom: 12),
                child: Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    _StatusPill(label: statusText, dotColor: statusColor),
                    if (ra.roomAcousticsEnabled && !ra.sensingMusic)
                      ExtActionChip(
                        label: room.hasMeasuredCalibration
                            ? s.roomHomePodMovedSpeaker
                            : s.roomHomePodSenseNow,
                        active: !room.hasMeasuredCalibration,
                        onTap: () => ra.speakerMovedResense(),
                      ),
                  ],
                ),
              ),
              if (ra.sensingMusic)
                Padding(
                  padding: const EdgeInsets.only(bottom: 12),
                  child: ExtGlassPanel(
                    width: double.infinity,
                    radius: 12,
                    padding: const EdgeInsets.all(12),
                    fallbackColor: P.raised,
                    fallbackSide: BorderSide(
                      color: accent.withValues(alpha: 0.55),
                    ),
                    child: Row(
                      children: [
                        Container(
                          width: 8,
                          height: 8,
                          decoration: squircle(4, color: accent),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: tx(
                            s.roomHomePodSensingActive,
                            12,
                            w: w600,
                            c: P.ink,
                            lines: 2,
                          ),
                        ),
                        const SizedBox(width: 8),
                        ExtActionChip(
                          label: s.actionCancel,
                          danger: true,
                          onTap: () => ra.cancelCalibration(),
                        ),
                      ],
                    ),
                  ),
                ),
              if (!ra.sensingMusic &&
                  !ra.calibrating &&
                  ra.lastCalibrationError != null)
                Padding(
                  padding: const EdgeInsets.only(bottom: 12),
                  child: ExtGlassPanel(
                    width: double.infinity,
                    radius: 12,
                    padding: const EdgeInsets.all(12),
                    fallbackColor: const Color(0x22FFB020),
                    fallbackSide: const BorderSide(color: Color(0x55FFB020)),
                    child: tx(
                      _roomError(s, ra.lastCalibrationError!),
                      12,
                      w: w600,
                      c: P.ink,
                      lines: 3,
                    ),
                  ),
                ),
              const ExtDivider(),
              if (ra.isMac && !ra.sensingMusic && !ra.calibrating) ...[
                _MacInputSelector(ra),
                const ExtDivider(),
              ],
              ExtSettingRow(
                label: s.roomHomePodAutoSenseLabel,
                hint: ra.isMac
                    ? L.roomMusicPrivacy
                    : s.roomHomePodAutoSenseHint,
                trailing: Toggle(
                  value: ra.autoSenseEnabled,
                  compact: true,
                  onChanged: (v) => ra.setAutoRoomSensing(v),
                ),
              ),
              const ExtDivider(),
              ExtSettingRow(
                label: s.roomProfilesLabel,
                trailing: LiquidGlassSiblings(
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      ExtActionChip(
                        label: s.roomAddButton,
                        onTap: () => _openRoomNameDialog(context),
                      ),
                      const SizedBox(width: 6),
                      ExtActionChip(
                        label: s.roomRenameButton,
                        onTap: () => _openRoomNameDialog(
                          context,
                          roomId: room.id,
                          initialName: room.name,
                        ),
                      ),
                      if (ra.rooms.length > 1) ...[
                        const SizedBox(width: 6),
                        ExtActionChip(
                          label: s.actionDelete,
                          danger: true,
                          onTap: () => ra.deleteRoom(room.id),
                        ),
                      ],
                    ],
                  ),
                ),
              ),
              Padding(
                padding: const EdgeInsets.only(bottom: 12),
                child: LiquidGlassSiblings(
                  child: Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      for (final item in ra.rooms)
                        ExtActionChip(
                          label: item.name,
                          active: item.id == room.id,
                          onTap: () => ra.selectRoom(item.id),
                        ),
                    ],
                  ),
                ),
              ),
              if (pro.supportsDevicePicker &&
                  pro.devices.any((d) => d.id != 'auto')) ...[
                const ExtDivider(),
                ExtSettingRow(
                  label: s.roomBoundDevicesLabel,
                  hint: s.roomBoundDevicesHint,
                  trailing: ExtActionChip(
                    label: s.actionRefresh,
                    onTap: pro.refreshDevices,
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.only(bottom: 12),
                  child: LiquidGlassSiblings(
                    child: Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        for (final dev in pro.devices)
                          if (dev.id != 'auto')
                            ExtActionChip(
                              label: dev.description,
                              active: room.boundDeviceIds.contains(dev.id),
                              onTap: () =>
                                  ra.toggleBoundDevice(room.id, dev.id),
                            ),
                      ],
                    ),
                  ),
                ),
                const ExtDivider(),
                ExtSettingRow(
                  label: s.roomAutoSwitchLabel,
                  hint: s.roomAutoSwitchHint,
                  trailing: Toggle(
                    value: ra.autoSwitchByDevice,
                    compact: true,
                    onChanged: (v) => ra.setAutoSwitchByDevice(v),
                  ),
                ),
              ],
              const ExtDivider(),
              ExtSettingRow(
                label: s.roomAutoBypassHeadphonesLabel,
                hint: s.roomAutoBypassHeadphonesHint,
                trailing: Toggle(
                  value: ra.autoBypassHeadphones,
                  compact: true,
                  onChanged: (v) => ra.setAutoBypassHeadphones(v),
                ),
              ),
            ],
          ),
        );

        final tuningCard = ExtSectionCard(
          title: s.roomTuningSectionTitle,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              ExtSliderRow(
                label: s.roomStrengthLabel,
                value: room.calibrationStrength,
                min: 0.0,
                max: 1.0,
                valueText: '${(room.calibrationStrength * 100).round()}%',
                onChanged: (v) => ra.setCalibrationStrength(v),
              ),
              const ExtDivider(),
              ExtSettingRow(
                label: s.roomAdaptiveLoudnessLabel,
                hint: s.roomHomePodExcursionHint,
                trailing: Toggle(
                  value: room.adaptiveLoudnessEnabled,
                  compact: true,
                  onChanged: (v) => ra.setAdaptiveLoudness(v),
                ),
              ),
              const ExtDivider(),
              ExtSettingRow(
                label: s.roomHomePodReduceBassLabel,
                hint: s.roomHomePodReduceBassHint,
                trailing: Toggle(
                  value: room.reduceBass,
                  compact: true,
                  onChanged: (v) => ra.setReduceBass(v),
                ),
              ),
              const ExtDivider(),
              ExtSettingRow(
                label: s.roomHomePodEnhanceDialogueLabel,
                hint: s.roomHomePodEnhanceDialogueHint,
                trailing: Toggle(
                  value: room.enhanceDialogue,
                  compact: true,
                  onChanged: (v) => ra.setEnhanceDialogue(v),
                ),
              ),
              const ExtDivider(),
              ExtSliderRow(
                label: s.roomHomePodSpatialLabel,
                hint: s.roomHomePodSpatialHint,
                value: room.spatialAmbience,
                min: 0.0,
                max: 1.0,
                valueText: '${(room.spatialAmbience * 100).round()}%',
                onChanged: (v) => ra.setSpatialAmbience(v),
              ),
              const ExtDivider(),
              ExtSettingRow(
                label: s.roomToneLabel,
                trailing: LiquidGlassSiblings(
                  child: Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    children: [
                      for (final pref in RoomTonePreference.values)
                        ExtActionChip(
                          label: _toneLabel(s, pref),
                          active: room.tonePreference == pref,
                          onTap: () => ra.setTonePreference(pref),
                        ),
                    ],
                  ),
                ),
              ),
              const ExtDivider(),
              ExtSettingRow(
                label: s.roomPlacementLabel,
                hint: s.roomPlacementHint,
                trailing: LiquidGlassSiblings(
                  child: Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    children: [
                      for (final place in const [
                        SpeakerPlacement.freeStanding,
                        SpeakerPlacement.nearWall,
                        SpeakerPlacement.corner,
                        SpeakerPlacement.tvBuiltIn,
                      ])
                        ExtActionChip(
                          label: _placementLabel(s, place),
                          active: room.placement == place,
                          onTap: () => ra.setPlacement(place),
                        ),
                    ],
                  ),
                ),
              ),
              const ExtDivider(),
              ExtSliderRow(
                label: s.roomWallBassLabel,
                value: room.wallBassTrimDb,
                min: -6.0,
                max: 3.0,
                valueText:
                    '${room.wallBassTrimDb >= 0 ? '+' : ''}${room.wallBassTrimDb.toStringAsFixed(1)} dB',
                onChanged: (v) => ra.setWallBassTrim(v),
              ),
              const ExtDivider(),
              ExtSliderRow(
                label: s.roomVocalClarityLabel,
                value: room.vocalClarityDb,
                min: -3.0,
                max: 4.0,
                valueText:
                    '${room.vocalClarityDb >= 0 ? '+' : ''}${room.vocalClarityDb.toStringAsFixed(1)} dB',
                onChanged: (v) => ra.setVocalClarity(v),
              ),
            ],
          ),
        );

        // Right column: Response Curve + Metadata + Advanced PEQ + Live Signal Path
        final meta = room.metadata;
        final isMusicSensed =
            meta != null &&
            (meta.captureSource == 'music_sensing' ||
                meta.captureSource == 'ambient_music');
        final captureBadge =
            meta == null || meta.captureSource == 'wizard_preset'
            ? s.roomBadgePresetOnly
            : isMusicSensed
            ? '${s.roomHomePodLockedBadge} · ${(meta.sampleRateHz / 1000).round()}kHz'
            : (meta.isLosslessRaw && !meta.agcDriftDetected
                  ? '${s.roomBadgeLosslessRaw} · ${(meta.sampleRateHz / 1000).round()}kHz/${meta.bitDepth}bit'
                  : s.roomBadgeConservative);

        final curveCard = ExtSectionCard(
          title: s.roomCurveSectionTitle,
          trailing: _StatusPill(
            label: captureBadge,
            dotColor:
                meta != null && meta.isLosslessRaw && !meta.agcDriftDetected
                ? const Color(0xFF34C759)
                : accent,
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const SizedBox(height: 8),
              ExtGlassPanel(
                width: double.infinity,
                height: 186,
                radius: 14,
                padding: const EdgeInsets.fromLTRB(10, 10, 10, 6),
                fallbackColor: P.raised,
                fallbackSide: BorderSide(color: P.line),
                child: CustomPaint(
                  painter: _RoomResponseCurvePainter(
                    measuredDb: measuredCurve,
                    effectiveDb: effectiveRoomCurve,
                    totalLoudnessDb: totalWithLoudnessCurve,
                    showLoudnessOverlay:
                        room.adaptiveLoudnessEnabled &&
                        loudnessBands.any((b) => b.gainDb.abs() > 0.1),
                    gridColor: P.line,
                    measuredColor: P.muted,
                    accentColor: accent,
                    labelStyle: ts(10, w: w600, c: P.muted, tnum: true),
                  ),
                ),
              ),
              const SizedBox(height: 10),
              Wrap(
                spacing: 14,
                runSpacing: 6,
                children: [
                  if (measuredCurve.isNotEmpty)
                    _LegendDot(
                      label: s.roomCurveLegendMeasured,
                      color: P.muted,
                      dashed: true,
                    ),
                  _LegendDot(label: s.roomCurveLegendEffective, color: accent),
                  if (room.adaptiveLoudnessEnabled &&
                      loudnessBands.any((b) => b.gainDb.abs() > 0.1))
                    _LegendDot(
                      label: s.roomCurveLegendLoudness,
                      color: const Color(0xFF34C759),
                    ),
                ],
              ),
              if (!room.hasMeasuredCalibration) ...[
                const SizedBox(height: 10),
                tx(s.roomNoMeasurementHint, 12, w: w500, c: P.muted, lines: 3),
              ],
              const SizedBox(height: 12),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  if (meta != null &&
                      meta.captureSource == 'music_sensing' &&
                      meta.coherenceScore > 0)
                    _MetricChip(
                      label: s.roomHomePodCoherenceLabel,
                      value: '${(meta.coherenceScore * 100).round()}%',
                    ),
                  if (meta != null && meta.measuredSnrDb > 0)
                    _MetricChip(
                      label: s.roomMetricSnr,
                      value: '${meta.measuredSnrDb.toStringAsFixed(1)} dB',
                    ),
                  _MetricChip(
                    label: s.roomMetricRolloff,
                    value: '${room.effectiveRolloffHz.round()} Hz',
                  ),
                  if (meta != null && meta.measurementPoints > 0)
                    _MetricChip(
                      label: s.roomMetricPoints,
                      value: '${meta.measurementPoints}',
                    ),
                  _MetricChip(
                    label: s.roomMetricHeadroom,
                    value: '${headroomDb.toStringAsFixed(1)} dB',
                  ),
                ],
              ),
              const SizedBox(height: 12),
              const ExtDivider(),
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 10),
                child: LiquidGlassSiblings(
                  child: Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      ExtActionChip(
                        label: _showAdvancedPeq
                            ? s.roomAdvancedToggleHide
                            : s.roomAdvancedToggleShow,
                        onTap: () => setState(
                          () => _showAdvancedPeq = !_showAdvancedPeq,
                        ),
                      ),
                      if (roomPeq.bands.isNotEmpty)
                        ExtActionChip(
                          label: s.roomCopyAutoEq,
                          onTap: () {
                            Clipboard.setData(
                              ClipboardData(text: exportRoomPeqAsAutoEq(room)),
                            );
                            showToast(s.roomAutoEqCopied);
                          },
                        ),
                      if (room.hasMeasuredCalibration)
                        ExtActionChip(
                          label: s.roomClearCalibration,
                          danger: true,
                          onTap: () => ra.clearActiveCalibration(),
                        ),
                    ],
                  ),
                ),
              ),
              if (_showAdvancedPeq) ...[
                Padding(
                  padding: const EdgeInsets.only(bottom: 12),
                  child: ExtGlassPanel(
                    width: double.infinity,
                    radius: 12,
                    padding: const EdgeInsets.all(12),
                    fallbackColor: P.raised,
                    fallbackSide: BorderSide(color: P.line),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        if (roomPeq.bands.isEmpty)
                          tx(s.actionNotSet, 12, w: w500, c: P.muted)
                        else
                          for (var i = 0; i < roomPeq.bands.length; i++)
                            Padding(
                              padding: const EdgeInsets.symmetric(vertical: 3),
                              child: Row(
                                children: [
                                  SizedBox(
                                    width: 24,
                                    child: tx(
                                      '#${i + 1}',
                                      11,
                                      w: w600,
                                      c: P.muted,
                                      tnum: true,
                                    ),
                                  ),
                                  SizedBox(
                                    width: 72,
                                    child: tx(
                                      '${roomPeq.bands[i].freqHz.round()} Hz',
                                      12,
                                      w: w700,
                                      c: P.ink,
                                      tnum: true,
                                    ),
                                  ),
                                  SizedBox(
                                    width: 74,
                                    child: tx(
                                      '${roomPeq.bands[i].gainDb >= 0 ? '+' : ''}${roomPeq.bands[i].gainDb.toStringAsFixed(2)} dB',
                                      12,
                                      w: w600,
                                      c: roomPeq.bands[i].gainDb < 0
                                          ? accent
                                          : P.ink,
                                      tnum: true,
                                    ),
                                  ),
                                  Expanded(
                                    child: tx(
                                      'Q ${roomPeq.bands[i].q.toStringAsFixed(2)} · ${roomPeq.bands[i].type.name}',
                                      11,
                                      w: w500,
                                      c: P.muted,
                                      tnum: true,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                      ],
                    ),
                  ),
                ),
              ],
            ],
          ),
        );

        return ExtTwoColumnLayout(
          left: [overviewCard, roomProfileCard, tuningCard],
          right: [
            curveCard,
            ExtSectionCard(
              title: s.signalPathTitle,
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 12),
                child: SignalPathCompactCard(app: app),
              ),
            ),
          ],
        );
      },
    );
  }
}

class _RoomCalibrationWizardBody extends StatefulWidget {
  const _RoomCalibrationWizardBody({required this.app, required this.close});

  final AppState app;
  final VoidCallback close;

  @override
  State<_RoomCalibrationWizardBody> createState() =>
      _RoomCalibrationWizardBodyState();
}

class _RoomCalibrationWizardBodyState
    extends State<_RoomCalibrationWizardBody> {
  int _points = 1;
  SpeakerPlacement _placement = SpeakerPlacement.freeStanding;

  @override
  void initState() {
    super.initState();
    _placement =
        widget.app.roomAcoustics.activeRoom?.placement ??
        SpeakerPlacement.freeStanding;
  }

  @override
  void dispose() {
    widget.app.roomAcoustics.setWizardOpen(false);
    super.dispose();
  }

  Future<void> _measure({NegotiatedSession? phone}) async {
    final ra = widget.app.roomAcoustics;
    if (ra.calibrating || ra.sensingMusic) return;

    await ra.runLocalSweepCalibration(points: _points, phone: phone);
  }

  @override
  Widget build(BuildContext context) {
    final ra = widget.app.roomAcoustics;
    final s = _extStrings();

    return ListenableBuilder(
      listenable: Listenable.merge([ra, widget.app.connect]),
      builder: (_, _) {
        final probe = ra.micProbe;
        final res = ra.pendingResult;
        final phones = <String, MapEntry<NegotiatedSession, String>>{};
        for (final entry in widget.app.connect.calibrationPeers.entries) {
          phones.putIfAbsent(entry.key.peerDeviceId, () => entry);
        }

        return Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // Step 1: Placement & points
            tx(s.roomWizardStep1, 14, w: w700, c: P.ink),
            const SizedBox(height: 8),
            LiquidGlassSiblings(
              child: Wrap(
                spacing: 6,
                runSpacing: 6,
                children: [
                  for (final (place, label) in [
                    (SpeakerPlacement.freeStanding, s.roomPlacementFree),
                    (SpeakerPlacement.nearWall, s.roomPlacementWall),
                    (SpeakerPlacement.corner, s.roomPlacementCorner),
                    (SpeakerPlacement.tvBuiltIn, s.roomPlacementTv),
                  ])
                    ExtActionChip(
                      label: label,
                      active: _placement == place,
                      onTap: () => setState(() => _placement = place),
                    ),
                ],
              ),
            ),
            const SizedBox(height: 14),
            tx(
              ra.isMac ? L.roomSweepStep : s.roomWizardStep2,
              14,
              w: w700,
              c: P.ink,
            ),
            const SizedBox(height: 8),
            ExtGlassPanel(
              width: double.infinity,
              radius: 12,
              padding: const EdgeInsets.all(12),
              fallbackColor: P.raised,
              fallbackSide: BorderSide(color: P.line),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (ra.isMac && !ra.calibrating) _MacInputSelector(ra),
                  Row(
                    children: [
                      Container(
                        width: 8,
                        height: 8,
                        decoration: squircle(
                          4,
                          color: probe.available
                              ? (probe.isLosslessRaw
                                    ? const Color(0xFF34C759)
                                    : const Color(0xFFFFB020))
                              : P.muted,
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: tx(
                          probe.available
                              ? '${probe.isLosslessRaw ? s.roomBadgeLosslessRaw : s.roomBadgeConservative} · ${(probe.sampleRateHz / 1000).round()} kHz / ${probe.bitDepth}-bit'
                              : ra.isMac
                              ? _roomError(s, probe.error)
                              : s.roomWizardMicUnsupported,
                          12,
                          w: w600,
                          c: P.ink,
                          lines: 2,
                        ),
                      ),
                    ],
                  ),
                  if (probe.deviceName.isNotEmpty) ...[
                    const SizedBox(height: 4),
                    tx(probe.deviceName, 11, w: w500, c: P.muted, lines: 1),
                  ],
                  const SizedBox(height: 10),
                  LiquidGlassSiblings(
                    child: Wrap(
                      spacing: 6,
                      runSpacing: 6,
                      children: [
                        ExtActionChip(
                          label: s.roomWizardPointsSingle,
                          active: _points == 1,
                          onTap: () => setState(() => _points = 1),
                        ),
                        ExtActionChip(
                          label: s.roomWizardPointsMulti,
                          active: _points == 3,
                          onTap: () => setState(() => _points = 3),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            if (ra.isMac && !ra.calibrating) ...[
              const SizedBox(height: 12),
              tx(
                '${L.roomPhoneAction} · ${s.roomWizardPointsSingle}',
                14,
                w: w700,
                c: P.ink,
                lines: 2,
              ),
              const SizedBox(height: 4),
              tx(L.roomPhoneHelp, 12, w: w500, c: P.muted, lines: 5),
              if (phones.isNotEmpty) ...[
                const SizedBox(height: 8),
                LiquidGlassSiblings(
                  child: Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      for (final phone in phones.values)
                        ExtActionChip(
                          key: ValueKey('room-phone-${phone.key.peerDeviceId}'),
                          label: '${L.roomPhoneAction} · ${phone.value}',
                          active: true,
                          onTap: () => _measure(phone: phone.key),
                        ),
                    ],
                  ),
                ),
              ],
            ],
            if (ra.calibrating) ...[
              const SizedBox(height: 12),
              ExtGlassPanel(
                width: double.infinity,
                radius: 12,
                padding: const EdgeInsets.all(12),
                fallbackColor: P.raised,
                fallbackSide: BorderSide(color: accent.withValues(alpha: 0.45)),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    tx(
                      switch (ra.calibrationPhase) {
                        'awaiting_phone' => L.roomPhoneWaiting,
                        'next_point' => L.roomMoveMic,
                        'preparing' => L.roomPreparing,
                        'analyzing' => L.roomAnalyzing,
                        _ =>
                          '${s.roomWizardRunning} (${ra.currentPointIndex}/${ra.totalPoints})',
                      },
                      12,
                      w: w600,
                      c: P.ink,
                      lines: 2,
                    ),
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 8,
                      runSpacing: 6,
                      children: [
                        if (ra.calibrationPhase == 'next_point')
                          ExtActionChip(
                            label: L.roomNextPoint,
                            active: true,
                            onTap: ra.nextMeasurementPoint,
                          ),
                        ExtActionChip(
                          label: s.actionCancel,
                          danger: true,
                          onTap: () => ra.cancelCalibration(),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ],
            if (ra.lastCalibrationError != null) ...[
              const SizedBox(height: 10),
              ExtGlassPanel(
                width: double.infinity,
                radius: 12,
                padding: const EdgeInsets.all(12),
                fallbackColor: const Color(0x22FF5C7A),
                fallbackSide: const BorderSide(color: Color(0x55FF5C7A)),
                child: tx(
                  _roomError(s, ra.lastCalibrationError!),
                  12,
                  w: w600,
                  c: P.ink,
                  lines: 3,
                ),
              ),
            ],
            if (res != null && res.ok) ...[
              const SizedBox(height: 14),
              tx(s.roomWizardStep3, 14, w: w700, c: P.ink),
              const SizedBox(height: 8),
              if (res.inspection.agcDriftDetected)
                Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: tx(
                    s.roomWizardErrAgc,
                    11,
                    w: w600,
                    c: const Color(0xFFFFB020),
                    lines: 2,
                  ),
                ),
              ExtGlassPanel(
                width: double.infinity,
                height: 132,
                radius: 12,
                padding: const EdgeInsets.all(8),
                fallbackColor: P.raised,
                fallbackSide: BorderSide(color: P.line),
                child: CustomPaint(
                  painter: _RoomResponseCurvePainter(
                    measuredDb: res.metadata.measuredCurveDb,
                    effectiveDb: res.metadata.predictedCurveDb,
                    totalLoudnessDb: const [],
                    showLoudnessOverlay: false,
                    gridColor: P.line,
                    measuredColor: P.muted,
                    accentColor: accent,
                    labelStyle: ts(10, w: w600, c: P.muted, tnum: true),
                  ),
                ),
              ),
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                runSpacing: 6,
                children: [
                  _MetricChip(
                    label: s.roomMetricSnr,
                    value:
                        '${res.metadata.measuredSnrDb.toStringAsFixed(1)} dB',
                  ),
                  _MetricChip(
                    label: s.roomMetricRolloff,
                    value: '${res.metadata.detectedRolloffHz.round()} Hz',
                  ),
                  _MetricChip(
                    label: 'PEQ',
                    value: '${res.fittedPeq.bands.length} bands',
                  ),
                ],
              ),
            ],
            const SizedBox(height: 18),
            if (!ra.calibrating && !ra.sensingMusic)
              LiquidGlassSiblings(
                child: Wrap(
                  alignment: WrapAlignment.end,
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    ExtActionChip(
                      label: s.roomWizardMethodPreset,
                      onTap: () async {
                        await ra.applyPlacementPreset(_placement);
                        widget.close();
                      },
                    ),
                    if (probe.available)
                      ExtActionChip(
                        label: s.roomWizardStartSweep,
                        active: res == null || !res.ok,
                        onTap: () => _measure(),
                      ),
                    if (res != null && res.ok)
                      ExtActionChip(
                        label: s.roomWizardApply,
                        active: true,
                        onTap: () async {
                          await ra.applyCalibrationResult(
                            res,
                            placement: _placement,
                          );
                          widget.close();
                        },
                      ),
                  ],
                ),
              ),
          ],
        );
      },
    );
  }
}

class _StatusPill extends StatelessWidget {
  const _StatusPill({required this.label, required this.dotColor});

  final String label;
  final Color dotColor;

  @override
  Widget build(BuildContext context) {
    return ExtGlassPanel(
      radius: 999,
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
      fallbackColor: P.raised,
      fallbackSide: BorderSide(color: P.line),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 7,
            height: 7,
            decoration: squircle(4, color: dotColor),
          ),
          const SizedBox(width: 6),
          tx(label, 11, w: w600, c: P.ink),
        ],
      ),
    );
  }
}

class _MetricChip extends StatelessWidget {
  const _MetricChip({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    return ExtGlassPanel(
      radius: 10,
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      fallbackColor: P.raised,
      fallbackSide: BorderSide(color: P.line),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          tx('$label ', 11, w: w500, c: P.muted),
          tx(value, 11, w: w700, c: P.ink, tnum: true),
        ],
      ),
    );
  }
}

class _LegendDot extends StatelessWidget {
  const _LegendDot({
    required this.label,
    required this.color,
    this.dashed = false,
  });

  final String label;
  final Color color;
  final bool dashed;

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: dashed ? 10 : 8,
          height: dashed ? 2 : 8,
          decoration: squircle(4, color: color),
        ),
        const SizedBox(width: 5),
        tx(label, 11, w: w600, c: P.muted),
      ],
    );
  }
}

/// Paints log-frequency response curves (20 Hz – 20 kHz, -12 dB .. +12 dB)
/// using active theme palette, accent color, and UI font style.
class _RoomResponseCurvePainter extends CustomPainter {
  const _RoomResponseCurvePainter({
    required this.measuredDb,
    required this.effectiveDb,
    required this.totalLoudnessDb,
    required this.showLoudnessOverlay,
    required this.gridColor,
    required this.measuredColor,
    required this.accentColor,
    required this.labelStyle,
  });

  final List<double> measuredDb;
  final List<double> effectiveDb;
  final List<double> totalLoudnessDb;
  final bool showLoudnessOverlay;
  final Color gridColor;
  final Color measuredColor;
  final Color accentColor;
  final TextStyle labelStyle;

  static const _minHz = 20.0;
  static const _maxHz = 20000.0;
  static const _rangeDb = 12.0;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.width <= 36 || size.height <= 36) return;
    const bottomPad = 18.0;
    const leftPad = 24.0;
    final plot = Rect.fromLTWH(
      leftPad,
      4,
      math.max(1.0, size.width - leftPad - 6),
      math.max(1.0, size.height - bottomPad - 6),
    );

    double xForHz(double hz) {
      final t = (math.log(hz / _minHz) / math.log(_maxHz / _minHz)).clamp(
        0.0,
        1.0,
      );
      return plot.left + plot.width * t;
    }

    double yForDb(double db) {
      final clamped = db.clamp(-_rangeDb, _rangeDb);
      final t = 0.5 - (clamped / (2.0 * _rangeDb));
      return plot.top + plot.height * t;
    }

    final gridPaint = Paint()
      ..color = gridColor.withValues(alpha: 0.7)
      ..strokeWidth = 1.0;

    // Horizontal dB lines (+6, 0, -6 dB)
    for (final db in const [6.0, 0.0, -6.0]) {
      final y = yForDb(db);
      canvas.drawLine(
        Offset(plot.left, y),
        Offset(plot.right, y),
        db == 0
            ? (Paint()
                ..color = gridColor
                ..strokeWidth = 1.2)
            : gridPaint,
      );
      final tp = TextPainter(
        text: TextSpan(
          text: db == 0 ? '0' : '${db > 0 ? '+' : ''}${db.round()}',
          style: labelStyle,
        ),
        textDirection: TextDirection.ltr,
      )..layout();
      tp.paint(canvas, Offset(2, y - tp.height / 2));
    }

    // Vertical log frequency ticks
    for (final (hz, text) in const [
      (50.0, '50'),
      (200.0, '200'),
      (1000.0, '1k'),
      (5000.0, '5k'),
      (16000.0, '16k'),
    ]) {
      final x = xForHz(hz);
      canvas.drawLine(Offset(x, plot.top), Offset(x, plot.bottom), gridPaint);
      final tp = TextPainter(
        text: TextSpan(text: text, style: labelStyle),
        textDirection: TextDirection.ltr,
      )..layout();
      tp.paint(
        canvas,
        Offset(
          (x - tp.width / 2).clamp(
            plot.left,
            math.max(plot.left, plot.right - tp.width),
          ),
          plot.bottom + 3,
        ),
      );
    }

    Path buildPath(List<double> curve) {
      final path = Path();
      if (curve.isEmpty) return path;
      for (var i = 0; i < curve.length; i++) {
        final t = curve.length == 1 ? 0.0 : i / (curve.length - 1);
        final x = plot.left + plot.width * t;
        final y = yForDb(curve[i]);
        if (i == 0) {
          path.moveTo(x, y);
        } else {
          path.lineTo(x, y);
        }
      }
      return path;
    }

    // 1. Measured pre-calibration curve (dashed muted line)
    if (measuredDb.length >= 2) {
      final p = buildPath(measuredDb);
      final dashPaint = Paint()
        ..color = measuredColor.withValues(alpha: 0.72)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.4;
      for (final metric in p.computeMetrics()) {
        var dist = 0.0;
        while (dist < metric.length) {
          final next = math.min(dist + 5.0, metric.length);
          canvas.drawPath(metric.extractPath(dist, next), dashPaint);
          dist += 9.0;
        }
      }
    }

    // 2. Total with adaptive loudness (subtle green overlay when active)
    if (showLoudnessOverlay && totalLoudnessDb.length >= 2) {
      final loudPath = buildPath(totalLoudnessDb);
      canvas.drawPath(
        loudPath,
        Paint()
          ..color = const Color(0xFF34C759).withValues(alpha: 0.8)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.6
          ..strokeJoin = StrokeJoin.round,
      );
    }

    // 3. Effective Room Acoustics curve with translucent accent fill
    if (effectiveDb.length >= 2) {
      final line = buildPath(effectiveDb);
      final fill = Path.from(line)
        ..lineTo(plot.right, yForDb(0))
        ..lineTo(plot.left, yForDb(0))
        ..close();
      canvas.drawPath(
        fill,
        Paint()
          ..color = accentColor.withValues(alpha: 0.14)
          ..style = PaintingStyle.fill,
      );
      canvas.drawPath(
        line,
        Paint()
          ..color = accentColor
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2.0
          ..strokeCap = StrokeCap.round
          ..strokeJoin = StrokeJoin.round,
      );
    }
  }

  @override
  bool shouldRepaint(_RoomResponseCurvePainter old) =>
      old.measuredDb != measuredDb ||
      old.effectiveDb != effectiveDb ||
      old.totalLoudnessDb != totalLoudnessDb ||
      old.showLoudnessOverlay != showLoudnessOverlay ||
      old.gridColor != gridColor ||
      old.measuredColor != measuredColor ||
      old.accentColor != accentColor ||
      old.labelStyle != labelStyle;
}
