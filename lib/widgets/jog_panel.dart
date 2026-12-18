import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import '../services/grbl_service.dart';
import 'icon_stepper_button.dart';

// Jog distances in mm, ascending.
const _kStepsXy = [0.01, 0.1, 1.0, 10.0, 20.0, 50.0];
const _kStepsZ = [0.01, 0.1, 1.0, 10.0];

class JogPanel extends StatelessWidget {
  final GrblService service;

  const JogPanel({super.key, required this.service});

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: service,
      builder: (context, _) {
        final enabled = service.isIdle;
        final step = service.stepMm;
        final stepZ = service.stepMmZ;
        return Padding(
          padding: const EdgeInsets.fromLTRB(10, 8, 10, 12),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              // XY and Z pads, each centred above its step selector
              Row(
                children: [
                  Expanded(
                    child: Center(
                      child: _JogGrid(cells: [
                        null,
                        _JogIconButton(
                          icon: Icons.keyboard_arrow_up,
                          enabled: enabled,
                          onTap: () => service.jog(0, step, 0),
                        ),
                        null,
                        _JogIconButton(
                          icon: Icons.keyboard_arrow_left,
                          enabled: enabled,
                          onTap: () => service.jog(-step, 0, 0),
                        ),
                        const _JogGridLabel('XY'),
                        _JogIconButton(
                          icon: Icons.keyboard_arrow_right,
                          enabled: enabled,
                          onTap: () => service.jog(step, 0, 0),
                        ),
                        null,
                        _JogIconButton(
                          icon: Icons.keyboard_arrow_down,
                          enabled: enabled,
                          onTap: () => service.jog(0, -step, 0),
                        ),
                        null,
                      ]),
                    ),
                  ),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Center(
                      child: _JogGrid(cells: [
                        null,
                        _JogIconButton(
                          icon: Icons.keyboard_arrow_up,
                          enabled: enabled,
                          onTap: () => service.jog(0, 0, stepZ),
                        ),
                        null,
                        null,
                        const _JogGridLabel('Z'),
                        null,
                        null,
                        _JogIconButton(
                          icon: Icons.keyboard_arrow_down,
                          enabled: enabled,
                          onTap: () => service.jog(0, 0, -stepZ),
                        ),
                        null,
                      ]),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 16),

              // ── Step selectors (no labels) ─────────────────────
              _StepRow(step: step, stepZ: stepZ, service: service),
              const Divider(height: 25, thickness: 1),

              // ── Commands ──────────────────────────────────────
              Row(
                children: [
                  Expanded(
                    child: _JogCommandButton(
                      label: 'Go Home',
                      icon: Icons.home,
                      enabled: enabled,
                      onTap: service.homeAll,
                    ),
                  ),
                  const SizedBox(width: 6),
                  Expanded(
                    child: _JogCommandButton(
                      label: 'Set Home',
                      icon: Icons.save,
                      enabled: enabled,
                      onTap: service.setOrigin,
                    ),
                  ),
                ],
              ),
            ],
          ),
        );
      },
    );
  }
}

// ---------------------------------------------------------------------------

/// 3×3 grid of jog buttons, shared by the XY and Z pads. [cells] are listed
/// row by row; null leaves a cell empty.
class _JogGrid extends StatelessWidget {
  final List<Widget?> cells;
  const _JogGrid({required this.cells}) : assert(cells.length == 9);

  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      spacing: 3,
      children: [
        for (var row = 0; row < 3; row++)
          Row(
            mainAxisSize: MainAxisSize.min,
            spacing: 4,
            children: [
              for (var col = 0; col < 3; col++)
                SizedBox(
                  width: _JogIconButton.width,
                  height: _JogIconButton.height,
                  child: cells[row * 3 + col],
                ),
            ],
          ),
      ],
    );
  }
}

/// Axis name shown in the centre cell of a [_JogGrid].
class _JogGridLabel extends StatelessWidget {
  final String text;
  const _JogGridLabel(this.text);

  @override
  Widget build(BuildContext context) => Center(
        child: Text(
          text,
          style: TextStyle(
            fontSize: 14,
            fontWeight: FontWeight.w700,
            color: Theme.of(context).colorScheme.onSurfaceVariant,
          ),
        ),
      );
}

// ---------------------------------------------------------------------------

/// Small square icon button used in the XY and Z jog pads. Distinct in shape from [IconStepperButton] (fixed 40×36,
/// neutral surface background, no active-color tint) so kept as its own
/// widget rather than forced into that family — see refactor-todo.md P6.
class _JogIconButton extends StatelessWidget {
  static const width = 40.0;
  static const height = 36.0;

  final IconData icon;
  final bool enabled;
  final VoidCallback onTap;

  const _JogIconButton({
    required this.icon,
    required this.enabled,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Material(
      color: enabled ? cs.surfaceContainerLow : cs.surfaceContainerLowest,
      borderRadius: BorderRadius.circular(5),
      child: InkWell(
        onTap: enabled ? onTap : null,
        borderRadius: BorderRadius.circular(5),
        child: SizedBox(
          width: width,
          height: height,
          child: Center(
            child: Icon(icon,
                size: 20,
                color: enabled ? cs.onSurface : cs.onSurfaceVariant),
          ),
        ),
      ),
    );
  }
}

// ---------------------------------------------------------------------------

String _fmt(double v) =>
    v >= 1 ? v.toInt().toString() : v.toStringAsFixed(v < 0.1 ? 2 : 1);

class _StepRow extends StatelessWidget {
  final double step;
  final double stepZ;
  final GrblService service;
  const _StepRow({required this.step, required this.stepZ, required this.service});

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Expanded(
          child: _StepSelector(
              steps: _kStepsXy, value: step, onSelect: service.setStep),
        ),
        const SizedBox(width: 6),
        Expanded(
          child: _StepSelector(
              steps: _kStepsZ, value: stepZ, onSelect: service.setStepZ),
        ),
      ],
    );
  }
}

/// Jog distance picker: −/+ or the mouse wheel move through [steps], a click
/// on the value opens the whole list.
class _StepSelector extends StatelessWidget {
  final List<double> steps;
  final double value;
  final void Function(double) onSelect;

  const _StepSelector({
    required this.steps,
    required this.value,
    required this.onSelect,
  });

  double? get _smaller => steps.where((s) => s < value).lastOrNull;
  double? get _larger => steps.where((s) => s > value).firstOrNull;

  void _onPointerSignal(PointerSignalEvent event) {
    if (event is! PointerScrollEvent || event.scrollDelta.dy == 0) return;
    // Registering claims the wheel, so the right panel does not scroll too.
    GestureBinding.instance.pointerSignalResolver.register(event, (_) {
      final next = event.scrollDelta.dy < 0 ? _larger : _smaller;
      if (next != null) onSelect(next);
    });
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final smaller = _smaller;
    final larger = _larger;
    return Listener(
      onPointerSignal: _onPointerSignal,
      child: Container(
        decoration: BoxDecoration(
          color: cs.surfaceContainerLowest,
          borderRadius: BorderRadius.circular(5),
        ),
        child: Row(
          children: [
            IconStepperButton(
              icon: Icons.remove,
              color: cs.primary,
              onTap: smaller == null ? null : () => onSelect(smaller),
            ),
            Expanded(
              child: PopupMenuButton<double>(
                tooltip: 'Jog step',
                initialValue: value,
                onSelected: onSelect,
                constraints: const BoxConstraints(minWidth: 84),
                itemBuilder: (_) => [
                  for (final s in steps)
                    PopupMenuItem(
                      value: s,
                      height: 30,
                      child: Text('${_fmt(s)} mm',
                          style: const TextStyle(fontSize: 12)),
                    ),
                ],
                child: SizedBox(
                  height: 26,
                  child: Center(
                    child: Text(
                      '${_fmt(value)} mm',
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w700,
                        color: cs.onSurface,
                      ),
                    ),
                  ),
                ),
              ),
            ),
            IconStepperButton(
              icon: Icons.add,
              color: cs.primary,
              onTap: larger == null ? null : () => onSelect(larger),
            ),
          ],
        ),
      ),
    );
  }
}

// ---------------------------------------------------------------------------

/// Full-width icon+label command button ("Go Home", "Set Home") — same
/// neutral-surface family as [_JogIconButton], different shape (icon +
/// text row instead of icon-only square), so named as a sibling rather
/// than merged with it.
class _JogCommandButton extends StatelessWidget {
  final String label;
  final IconData icon;
  final bool enabled;
  final VoidCallback onTap;

  const _JogCommandButton({
    required this.label,
    required this.icon,
    required this.enabled,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Material(
      color: enabled ? cs.surfaceContainerLow : cs.surfaceContainerLowest,
      borderRadius: BorderRadius.circular(5),
      child: InkWell(
        onTap: enabled ? onTap : null,
        borderRadius: BorderRadius.circular(5),
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 6),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(icon,
                  size: 13,
                  color: enabled ? cs.onSurfaceVariant : cs.onSurfaceVariant.withValues(alpha: 0.5)),
              const SizedBox(width: 4),
              Text(
                label,
                style: TextStyle(
                  fontSize: 11,
                  color: enabled ? cs.onSurface : cs.onSurfaceVariant,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
