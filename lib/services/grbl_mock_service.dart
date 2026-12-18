import 'dart:async';
import 'dart:math' as math;
import 'dart:ui';
import 'package:flutter/scheduler.dart';
import 'package:path_drawing/path_drawing.dart';
import '../models/svg_document.dart';
import '../machines/gcode/gcode_strategy.dart';
import '../machines/machine_mode.dart';
import '../models/operation_type.dart';
import '../geometry/affine.dart';
import 'gcode_format.dart';
import '../geometry/fill_toolpath.dart';
import '../geometry/fill_batches.dart';
import '../geometry/negative_fill.dart';
import 'grbl_service.dart';
import '../geometry/path_offset.dart';
import '../geometry/svg_node_walker.dart';

// label is empty for rapid-move steps (cursor jumps to path start without
// updating the displayed label).
typedef _Step = ({String label, double x, double y});

class GrblMockService extends GrblService {
  bool _jobPaused = false;
  bool _disposed = false;
  List<_Step> _jobSteps = [];
  Timer? _jobTimer;
  String _prevStepLabel = '';

  @override
  bool get isJobPaused => _jobPaused;

  // ── Connection ───────────────────────────────────────────────────

  @override
  bool get isMock => true;

  void connect() {
    if (connected) return;
    SchedulerBinding.instance.addPostFrameCallback((_) {
      if (_disposed || connected) return;
      logRx("Grbl 1.1h ['\$' for help]");
      logRx("[MSG:'\$H'|'\$X' to unlock]");
      connected = true;
      notifyListeners();
    });
  }

  @override
  void disconnect() {
    if (_moveTimer?.isActive ?? false) {
      _moveTimer!.cancel();
      status = MachineStatus.idle;
    }
    connected = false;
    notifyListeners();
  }

  // Simulated firmware state, separate from the app-side machineSettings
  // so mismatches can be reproduced/tested. Defaults to the app's current
  // machine type the first time it's queried after connecting.
  MachineType? _mockDeviceType;

  @override
  Future<MachineType?> queryMachineType() async {
    if (!connected || isJobActive) return null;
    _mockDeviceType ??= machineSettings.machineType;
    return _mockDeviceType;
  }

  @override
  Future<bool> setDeviceLaserMode(bool enabled) async {
    if (!connected || isJobActive) return false;
    _mockDeviceType = enabled ? MachineType.laser : MachineType.mill;
    return true;
  }

  @override
  void sendCommand(String cmd) {
    logTx(cmd);
    logRx('ok');
  }

  // ── Jogging ──────────────────────────────────────────────────────

  @override
  void jog(double dx, double dy, double dz) {
    if (!isIdle) return;
    final cmd = jogCommand(dx, dy, dz);
    if (cmd == null) return;
    prepareToolForJog();
    logTx(cmd);
    _simulateMove(MachineStatus.jog, x + dx, y + dy, z + dz,
        mmPerSec: jogSpeedFor(dx, dy, dz));
  }

  @override
  void jogTo(double tx, double ty) {
    if (!isIdle) return;
    prepareToolForJog();
    jogToCommands(tx, ty).forEach(sendCommand);
    _simulateMove(MachineStatus.jog, tx, ty, jogToZ,
        mmPerSec: machineSettings.common.jogSpeedXy);
  }

  static const _rapidMmPerSec = 100.0;
  static const _moveTick = Duration(milliseconds: 40);
  Timer? _moveTimer;

  /// Moves in a straight line to the target over a realistic time.
  void _simulateMove(MachineStatus moveStatus, double tx, double ty, double tz,
      {required double mmPerSec}) {
    final (sx, sy, sz) = (x, y, z);
    final distance = math.sqrt(
        math.pow(tx - sx, 2) + math.pow(ty - sy, 2) + math.pow(tz - sz, 2));
    final ticks = math.max(
        3, (distance / mmPerSec * 1000 / _moveTick.inMilliseconds).ceil());
    setMachineStatus(moveStatus);
    _moveTimer?.cancel();
    _moveTimer = Timer.periodic(_moveTick, (timer) {
      final t = timer.tick / ticks;
      final done = t >= 1 || status != moveStatus;
      if (status == moveStatus) {
        x = _round(t >= 1 ? tx : sx + (tx - sx) * t);
        y = _round(t >= 1 ? ty : sy + (ty - sy) * t);
        z = _round(t >= 1 ? tz : sz + (tz - sz) * t);
      }
      if (!done) {
        notifyListeners();
        return;
      }
      timer.cancel();
      if (t >= 1) {
        logRx('ok');
        setMachineStatus(MachineStatus.idle);
      }
    });
  }

  @override
  void cancelJog() {
    _moveTimer?.cancel();
    turnToolOffWhenIdle();
    setMachineStatus(MachineStatus.idle);
  }

  @override
  void homeAll() {
    if (!connected) return;
    _jobTimer?.cancel();
    logTx('G0 X0 Y0 Z0');
    _simulateMove(MachineStatus.run, 0, 0, 0, mmPerSec: _rapidMmPerSec);
  }

  @override
  void setOrigin() {
    if (!isIdle) return;
    logTx('G10 L20 P1 X0 Y0 Z0');
    logRx('ok');
    x = 0; y = 0; z = 0;
    homeSet = true;
    notifyListeners();
  }

  // ── Job execution ────────────────────────────────────────────────

  @override
  void startJob(SvgDocument document) {
    if (!isIdle) return;
    _jobSteps = _collectSteps(document);
    if (_jobSteps.isEmpty) return;

    logTx('G21'); logRx('ok');
    logTx('G90'); logRx('ok');
    logTx('M5 S0'); logRx('ok');
    logTx('G0 X0.000 Y0.000'); logRx('ok');

    jobProgress = 0.0;
    jobCurrentStep = 0;
    _jobPaused = false;
    _prevStepLabel = '';
    setMachineStatus(MachineStatus.run);
    _advance();
  }

  @override
  void startLines(List<String> lines) {
    if (!isIdle || lines.isEmpty) return;
    logTx('; --- focus test ---');
    for (final line in lines) {
      logTx(line);
    }
    logRx('ok');
    jobProgress = 0.0;
    jobCurrentStep = 0;
    jobCurrentLabel = '';
    setMachineStatus(MachineStatus.run);
    Future.delayed(const Duration(milliseconds: 300), () {
      if (_disposed) return;
      jobProgress = 0.0;
      jobCurrentLabel = '';
      setMachineStatus(MachineStatus.idle);
    });
  }

  @override
  void pauseJob() {
    if (!isJobRunning || _jobPaused) return;
    _jobPaused = true;
    _jobTimer?.cancel();
    logTx('!');
    logRx('ok');
    notifyListeners();
  }

  @override
  void resumeJob() {
    if (!isJobRunning || !_jobPaused) return;
    _jobPaused = false;
    logTx('~');
    logRx('ok');
    _advance();
  }

  @override
  void stopJob() {
    _jobTimer?.cancel();
    _moveTimer?.cancel();
    _jobSteps = [];
    jobProgress = 0.0;
    jobCurrentStep = 0;
    jobCurrentLabel = '';
    _jobPaused = false;
    _prevStepLabel = '';
    logTx('\x18'); // Ctrl-X soft-reset
    logRx("Grbl 1.1h ['\$' for help]");
    logTx('\$X');
    logRx('ok');
    setMachineStatus(MachineStatus.idle);
  }

  void _advance() {
    if (jobCurrentStep >= _jobSteps.length) {
      logTx('M5 S0'); logRx('ok');
      logTx('G0 X0.000 Y0.000'); logRx('ok');
      logTx('M2'); logRx('ok');
      _jobSteps = [];
      jobProgress = 0.0;
      jobCurrentStep = 0;
      jobCurrentLabel = '';
      _jobPaused = false;
      _prevStepLabel = '';
      x = 0; y = 0; z = 0;
      setMachineStatus(MachineStatus.idle);
      return;
    }

    final step = _jobSteps[jobCurrentStep];

    if (step.label.isNotEmpty && step.label != _prevStepLabel) {
      // New path — log header + rapid + laser-on
      _prevStepLabel = step.label;
      logTx('; --- ${step.label} ---');
      logTx('G0 X${formatGcodeNumber(step.x)} Y${formatGcodeNumber(step.y)}'); logRx('ok');
      logTx('M3 S500'); logRx('ok');
    } else if (step.label.isNotEmpty && jobCurrentStep % 6 == 0) {
      // Sample every 6th feed-move to keep log readable
      logTx('G1 X${formatGcodeNumber(step.x)} Y${formatGcodeNumber(step.y)} F1000'); logRx('ok');
    }

    if (step.label.isNotEmpty) jobCurrentLabel = step.label;
    jobProgress = jobCurrentStep / _jobSteps.length;
    x = step.x;
    y = step.y;
    notifyListeners();
    _jobTimer = Timer(const Duration(milliseconds: 40), () {
      jobCurrentStep++;
      _advance();
    });
  }

  // ── Step collection ───────────────────────────────────────────────

  List<_Step> _collectSteps(SvgDocument doc) {
    final steps = <_Step>[];
    final strategy = GcodeStrategy.of(machineSettings);
    final fillBatches = collectFillBatches(doc.roots);

    walkSvgNodes(doc.roots, (n, m, eff, effSettings) {
      final negative = isNegativeFillGroup(n);
      if (!negative &&
          (!isActiveOp(n.pathData, eff) ||
              isCoveredByNegativeFill(n, eff, effSettings))) {
        return;
      }
      final op = negative ? OperationType.fill : eff!;
      final batch = fillBatches[n];
      if (op == OperationType.fill && !negative && batch == null) return;
      final name = batch?.label ?? n.label;
      final passes = effectivePassesFor(op, effSettings);
      for (var pass = 0; pass < passes; pass++) {
        final fill = negative
            ? _subsampleFill(
                computeNegativeFillToolpath(
                    doc.viewBox, negativeFillObstacles(n, m),
                    direction: n.settings.fillDirection,
                    linesPerMm: n.settings.linesPerMm,
                    spotDiameter: strategy.fillSpotDiameter,
                    outline: n.settings.fillOutline),
                doc.viewBox)
            : op == OperationType.fill
                ? _subsampleFill(
                    batch!.toolpath(strategy.fillSpotDiameter), doc.viewBox)
                : null;
        final pts = fill != null
            ? fill.lines
            : _samplePath(n.pathData!, m, doc.viewBox,
                offsetDeltaMm: op == OperationType.cut
                    ? strategy.cutOffsetDelta(effSettings)
                    : 0.0);
        if (pts.isEmpty) continue;
        final label = passes > 1
            ? '${op.label}: $name (pass ${pass + 1}/$passes)'
            : '${op.label}: $name';
        if (fill != null) {
          // Each pair of pts is one scanline: rapid to start, feed to end
          for (var i = 0; i < pts.length - 1; i += 2) {
            steps.add((label: '', x: pts[i].dx, y: pts[i].dy));
            steps.add((label: label, x: pts[i].dx, y: pts[i].dy));
            steps.add((label: label, x: pts[i + 1].dx, y: pts[i + 1].dy));
          }
          // Outline pass after fill
          for (final outline in fill.outline) {
            if (outline.isNotEmpty) {
              final outlineLabel = 'Fill outline: $name';
              steps.add((label: '', x: outline.first.dx, y: outline.first.dy));
              for (final pt in outline) {
                steps.add((label: outlineLabel, x: pt.dx, y: pt.dy));
              }
            }
          }
        } else {
          steps.add((label: '', x: pts.first.dx, y: pts.first.dy));
          for (final pt in pts) {
            steps.add((label: label, x: pt.dx, y: pt.dy));
          }
        }
      }
    });

    return steps;
  }

  // Sample ~20 evenly-spaced points from all contours of a path, transformed
  // to machine coordinates (origin at bottom-left, Y-up). Each contour is
  // offset independently (for Cut) before being flattened into one list.
  List<Offset> _samplePath(String pathData, SvgAffine xform, Rect vb,
      {double offsetDeltaMm = 0.0}) {
    try {
      final path = parseSvgPathData(pathData);
      final metrics = path.computeMetrics().toList();
      if (metrics.isEmpty) return [];

      const totalPoints = 20;
      final perContour = math.max(3, totalPoints ~/ math.max(1, metrics.length));
      final pts = <Offset>[];

      for (final metric in metrics) {
        var contourPts = <Offset>[];
        for (var i = 0; i <= perContour; i++) {
          final d = metric.length * i / perContour;
          final t = metric.getTangentForOffset(d);
          if (t != null) {
            final tp = xform.apply(t.position);
            contourPts.add(Offset(tp.dx - vb.left, vb.bottom - tp.dy));
          }
        }
        if (offsetDeltaMm != 0) {
          contourPts = PathOffset.offsetClosedContour(contourPts, offsetDeltaMm);
        }
        pts.addAll(contourPts);
      }
      return pts;
    } catch (_) {
      return [];
    }
  }

  // Returns fill lines as [start, end, start, end, ...] pairs plus outline
  // contours, all in machine coords. Subsamples to at most 60 lines and ~20
  // points per outline so the animation doesn't run for too long.
  ({List<Offset> lines, List<List<Offset>> outline}) _subsampleFill(
      FillToolpath fill, Rect vb) {
    Offset toMachine(Offset p) => Offset(p.dx - vb.left, vb.bottom - p.dy);

    final outline = [
      for (final c in fill.outline)
        [
          for (var i = 0; i < c.length; i += math.max(1, c.length ~/ 20))
            toMachine(c[i]),
          toMachine(c.last),
        ],
    ];

    var lines = fill.lines;
    if (lines.isEmpty) return (lines: <Offset>[], outline: outline);

    const maxLines = 60;
    if (lines.length > maxLines) {
      final stride = lines.length / maxLines;
      lines = [
        for (var i = 0.0; i < lines.length; i += stride) lines[i.toInt()]
      ];
    }

    final pts = <Offset>[];
    for (final line in lines) {
      pts.add(toMachine(line.$1));
      pts.add(toMachine(line.$2));
    }
    return (lines: pts, outline: outline);
  }

  double _round(double v) => (v * 1000).roundToDouble() / 1000;

  @override
  void dispose() {
    _disposed = true;
    _jobTimer?.cancel();
    _moveTimer?.cancel();
    super.dispose();
  }
}
