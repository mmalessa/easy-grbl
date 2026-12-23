import 'package:flutter/material.dart';
import '../machines/machine_mode.dart';
import '../models/svg_document.dart';
import '../services/grbl_service.dart';
import '../services/toolpath.dart';
import 'code_panel.dart';
import 'jog_panel.dart';
import 'position_panel.dart';
import 'run_panel.dart';
import 'panel_section_header.dart';

class RightPanel extends StatelessWidget {
  final SvgDocument? document;
  final GrblService service;
  final MachineType machineType;
  final JobExtent? jobExtent;
  final VoidCallback? onToggleConnect;
  final VoidCallback? onStartJob;
  final VoidCallback? onExportGcode;

  static const _minCodeHeight = 100.0;

  const RightPanel({
    super.key,
    required this.document,
    required this.service,
    required this.machineType,
    this.jobExtent,
    this.onToggleConnect,
    this.onStartJob,
    this.onExportGcode,
  });

  @override
  Widget build(BuildContext context) {
    final profile = machineType.profile;
    return Container(
      color: Theme.of(context).colorScheme.surface,
      // Code takes the spare height; when the window is too low for all
      // sections, the whole panel scrolls instead of being cut off.
      child: LayoutBuilder(
        builder: (context, constraints) => SingleChildScrollView(
          child: ConstrainedBox(
            constraints: BoxConstraints(minHeight: constraints.maxHeight),
            child: IntrinsicHeight(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  // ── Machine ──────────────────────────────────────────────────
                  PanelSectionHeader(
                    title: 'Machine · ${profile.displayName}',
                    icon: profile.icon,
                  ),
                  _MachinePanel(service: service, onToggleConnect: onToggleConnect),

                  // ── Run Job ──────────────────────────────────────────────────
                  const Divider(height: 1, thickness: 1),
                  PanelSectionHeader(
                    title: 'Run Job',
                    icon: Icons.play_circle_outline,
                  ),
                  RunPanel(
                    document: document,
                    service: service,
                    onStartJob: onStartJob,
                    onExportGcode: onExportGcode,
                  ),

                  // ── Code ─────────────────────────────────────────────────────
                  const Divider(height: 1, thickness: 1),
                  PanelSectionHeader(
                    title: 'Code',
                    icon: Icons.terminal,
                  ),
                  Expanded(
                    child: SizedBox(
                      height: _minCodeHeight,
                      child: CodePanel(service: service),
                    ),
                  ),

                  // ── Laser ────────────────────────────────────────────────────
                  if (machineType == MachineType.laser) ...[
                    const Divider(height: 1, thickness: 1),
                    PanelSectionHeader(
                      title: 'Laser',
                      icon: Icons.lightbulb_outline,
                    ),
                    _LaserControl(service: service),
                  ],

                  // ── Position ─────────────────────────────────────────────────
                  const Divider(height: 1, thickness: 1),
                  PanelSectionHeader(
                    title: 'Position',
                    icon: Icons.my_location_outlined,
                  ),
                  PositionPanel(service: service),

                  // ── Jog ──────────────────────────────────────────────────────
                  const Divider(height: 1, thickness: 1),
                  PanelSectionHeader(
                    title: 'Jog',
                    icon: Icons.gamepad_outlined,
                  ),
                  JogPanel(service: service, jobExtent: jobExtent),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

// ---------------------------------------------------------------------------

class _MachinePanel extends StatelessWidget {
  final GrblService service;
  final VoidCallback? onToggleConnect;

  const _MachinePanel({required this.service, this.onToggleConnect});

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: service,
      builder: (context, _) {
        final cs = Theme.of(context).colorScheme;
        final connected = service.connected;
        final mock = service.isMock;

        final Color btnColor;
        final IconData btnIcon;
        final String btnLabel;
        final String statusLabel;

        if (!connected) {
          btnColor = cs.primary;
          btnIcon = Icons.link;
          btnLabel = 'Connect';
          statusLabel = 'Not connected';
        } else if (mock) {
          btnColor = const Color(0xFF8BC34A);
          btnIcon = Icons.link_off;
          btnLabel = 'Disconnect';
          statusLabel = 'Mock';
        } else {
          btnColor = const Color(0xFF2E7D32);
          btnIcon = Icons.link_off;
          btnLabel = 'Disconnect';
          statusLabel = 'Connected';
        }

        return Padding(
          padding: const EdgeInsets.fromLTRB(10, 6, 10, 10),
          child: Row(
            children: [
              Container(
                width: 7,
                height: 7,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: connected ? btnColor : cs.onSurfaceVariant.withValues(alpha: 0.35),
                ),
              ),
              const SizedBox(width: 7),
              Expanded(
                child: Text(
                  statusLabel,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 11,
                    color: connected ? btnColor : cs.onSurfaceVariant,
                    fontWeight: connected ? FontWeight.w600 : FontWeight.normal,
                  ),
                ),
              ),
              SizedBox(
                height: 28,
                child: FilledButton.icon(
                  onPressed: onToggleConnect,
                  style: FilledButton.styleFrom(
                    backgroundColor: connected
                        ? btnColor.withValues(alpha: 0.12)
                        : btnColor,
                    foregroundColor: connected ? btnColor : cs.onPrimary,
                    padding: const EdgeInsets.symmetric(horizontal: 10),
                    textStyle: const TextStyle(fontSize: 11, fontWeight: FontWeight.w600),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(5),
                      side: connected
                          ? BorderSide(color: btnColor.withValues(alpha: 0.4))
                          : BorderSide.none,
                    ),
                  ),
                  icon: Icon(btnIcon, size: 13),
                  label: Text(btnLabel),
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}

// ---------------------------------------------------------------------------

/// Manual laser on/off toggle, a power slider (percent of `sMax`) and a
/// steady/blink toggle (blinking has a fixed power).
class _LaserControl extends StatelessWidget {
  final GrblService service;

  const _LaserControl({required this.service});

  static const _onColor = Color(0xFFFFB300);

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: service,
      builder: (context, _) {
        final cs = Theme.of(context).colorScheme;
        final on = service.laserOn;
        final canToggle = on || service.isIdle;
        final canBlinkToggle = !on || service.isIdle;
        final color = on ? _onColor : cs.primary;
        final blink = service.laserBlink;
        final power =
            blink ? GrblService.blinkPowerPct : service.laserPowerPct;

        return Padding(
          padding: const EdgeInsets.fromLTRB(4, 6, 4, 8),
          child: Row(
            children: [
              IconButton(
                onPressed: canToggle ? () => service.setLaserOn(!on) : null,
                tooltip: service.laserOffPending
                    ? 'Laser goes off when the motion ends'
                    : on
                        ? 'Laser off'
                        : 'Laser on',
                iconSize: 18,
                visualDensity: VisualDensity.compact,
                color: on ? _onColor : cs.onSurfaceVariant,
                icon: Icon(on ? Icons.lightbulb : Icons.lightbulb_outline),
              ),
              Expanded(
                child: SliderTheme(
                  data: SliderThemeData(
                    activeTrackColor: color,
                    thumbColor: color,
                    overlayColor: color.withValues(alpha: 0.15),
                    inactiveTrackColor: cs.surfaceContainerHighest,
                    trackHeight: 2,
                    thumbShape:
                        const RoundSliderThumbShape(enabledThumbRadius: 6),
                    overlayShape:
                        const RoundSliderOverlayShape(overlayRadius: 14),
                  ),
                  child: SizedBox(
                    height: 28,
                    child: Slider(
                      value: power,
                      min: 0,
                      max: GrblService.laserPowerMaxPct,
                      divisions: (GrblService.laserPowerMaxPct /
                              GrblService.laserPowerStepPct)
                          .round(),
                      onChanged: blink
                          ? null
                          : (v) => service.setLaserPower(v, apply: false),
                      onChangeEnd: (v) => service.setLaserPower(v),
                    ),
                  ),
                ),
              ),
              SizedBox(
                width: 40,
                child: Text(
                  '${power.toStringAsFixed(1)}%',
                  textAlign: TextAlign.right,
                  style: TextStyle(
                      fontSize: 12, fontWeight: FontWeight.w700, color: color),
                ),
              ),
              IconButton(
                onPressed: canBlinkToggle
                    ? () => service.setLaserBlink(!blink)
                    : null,
                tooltip: blink
                    ? 'Blink mode is on (10 ms flash every 1 s at 0.1%)'
                    : 'Blink mode: 10 ms flash every 1 s at 0.1%',
                iconSize: 18,
                visualDensity: VisualDensity.compact,
                isSelected: blink,
                color: blink ? color : cs.onSurfaceVariant,
                icon: Icon(blink ? Icons.flash_on : Icons.flash_off),
              ),
            ],
          ),
        );
      },
    );
  }
}
