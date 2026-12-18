import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import '../models/svg_document.dart';
import '../machines/machine_settings.dart';
import '../machines/machine_mode.dart';
import '../models/machine_state.dart';
import '../models/job_state.dart';
import 'comm_log.dart';
import 'gcode_format.dart';

export '../models/machine_state.dart' show MachineStatus, MachineStatusDisplay;
export 'comm_log.dart' show LogEntry;

/// Base class for GRBL connections (mock/serial). Composes the four
/// concerns a device connection needs to track — communication log
/// ([CommLog]), machine pose/status ([MachineState]), job-in-progress state
/// ([JobState]), and machine configuration ([MachineSettings]) — behind the
/// same flat, `ChangeNotifier`-friendly API the UI already consumes.
abstract class GrblService extends ChangeNotifier {
  // ── Communication log ────────────────────────────────────────────
  late final CommLog _log = CommLog(notifyListeners);
  List<LogEntry> get commLog => _log.entries;

  void logTx(String text) => _log.tx(text);
  void logRx(String text) => _log.rx(text);

  // ── Machine state (pose/status/jog-step) ──────────────────────────
  final MachineState _machine = MachineState();
  double get x => _machine.x;
  set x(double v) => _machine.x = v;
  double get y => _machine.y;
  set y(double v) => _machine.y = v;
  double get z => _machine.z;
  set z(double v) => _machine.z = v;
  MachineStatus get status => _machine.status;
  set status(MachineStatus v) {
    _machine.status = v;
    // Jobs, homing and alarms (soft reset) all leave the laser off.
    if (v == MachineStatus.run ||
        v == MachineStatus.homing ||
        v == MachineStatus.alarm) {
      _laserOn = false;
    }
  }
  double get stepMm => _machine.stepMm;
  set stepMm(double v) => _machine.stepMm = v;
  double get stepMmZ => _machine.stepMmZ;
  set stepMmZ(double v) => _machine.stepMmZ = v;
  bool get connected => _machine.connected;
  set connected(bool v) {
    _machine.connected = v;
    if (!v) _laserOn = false;
  }

  // ── Machine configuration ──────────────────────────────────────────
  MachineSettings machineSettings = const MachineSettings();

  // ── Manual laser (test fire / pointer) ───────────────────────────
  bool _laserOn = false;
  /// Manual laser power is meant for beam focusing and tool positioning, so
  /// it is limited to a low range with 0.1 % resolution.
  static const double laserPowerMaxPct = 2.0;
  static const double laserPowerStepPct = 0.1;

  // Stored in tenths of a percent to avoid floating-point drift.
  int _laserPowerTenths = 10;
  bool get laserOn => _laserOn;
  double get laserPowerPct => _laserPowerTenths / 10;

  /// `S` value for the manual laser; fractional when `sMax` is small
  /// (GRBL accepts decimal `S` words).
  String get _laserS {
    final s = machineSettings.laser.sMax * _laserPowerTenths / 1000;
    final str = s.toStringAsFixed(2);
    return str.replaceFirst(RegExp(r'\.?0+$'), '');
  }

  /// Turns the laser on at [laserPowerPct] or off. `G1` makes GRBL fire the
  /// laser while stationary when laser mode ($32=1) is enabled.
  void setLaserOn(bool on) {
    if (on && !isIdle) return;
    if (!on && !_laserOn) return;
    _laserOn = on;
    sendCommand(on ? 'G1 F100 M3 S$_laserS' : 'M5 S0');
    notifyListeners();
  }

  /// Sets the manual laser power (0–[laserPowerMaxPct] %, rounded to
  /// [laserPowerStepPct]). With [apply] the new power is sent to the machine
  /// immediately if the laser is on.
  void setLaserPower(double pct, {bool apply = true}) {
    _laserPowerTenths =
        (pct * 10).round().clamp(0, (laserPowerMaxPct * 10).round());
    if (apply && _laserOn) sendCommand('G1 F100 M3 S$_laserS');
    notifyListeners();
  }

  // ── Job state ────────────────────────────────────────────────────
  final JobState _job = JobState();
  double get jobProgress => _job.progress;
  set jobProgress(double v) => _job.progress = v;
  int get jobCurrentStep => _job.currentStep;
  set jobCurrentStep(int v) => _job.currentStep = v;
  String get jobCurrentLabel => _job.currentLabel;
  set jobCurrentLabel(String v) => _job.currentLabel = v;

  // ── Concrete getters ─────────────────────────────────────────────
  bool get isIdle => connected && status == MachineStatus.idle;
  bool get isJobRunning => status == MachineStatus.run;
  bool get isMock => false;
  bool get isJobPaused;

  /// A job is streaming or paused mid-stream — extra commands (e.g. `$$`)
  /// would steal its acks.
  bool get isJobActive => isJobRunning || isJobPaused;

  // ── Concrete helpers (shared by all implementations) ─────────────

  void setStep(double step) {
    stepMm = step;
    notifyListeners();
  }

  void setStepZ(double step) {
    stepMmZ = step;
    notifyListeners();
  }

  void setMachineStatus(MachineStatus s) {
    status = s;
    notifyListeners();
  }

  /// Queries the connected device for its actual configured machine type
  /// (laser vs. mill), independent of the app-side [machineSettings].
  /// Returns null if not connected or the device didn't report it.
  Future<MachineType?> queryMachineType() async => null;

  /// Writes the device's GRBL $32 laser-mode flag. Returns true on ack.
  Future<bool> setDeviceLaserMode(bool enabled) async => false;

  // ── Abstract operations ──────────────────────────────────────────
  /// Sends a single command immediately (outside job streaming).
  @protected
  void sendCommand(String cmd);
  void disconnect();
  void jog(double dx, double dy, double dz);

  /// Jog speed (mm/s) for a relative move.
  @protected
  double jogSpeedFor(double dx, double dy, double dz) {
    final common = machineSettings.common;
    if (dz == 0) return common.jogSpeedXy;
    if (dx == 0 && dy == 0) return common.jogSpeedZ;
    return math.min(common.jogSpeedXy, common.jogSpeedZ);
  }

  /// GRBL jog command for a relative move, at the jog speeds from Machine
  /// Settings (the slower one when Z moves together with X/Y). Null when
  /// there is nothing to move.
  @protected
  String? jogCommand(double dx, double dy, double dz) {
    final axes = [
      if (dx != 0) 'X${formatGcodeNumber(dx)}',
      if (dy != 0) 'Y${formatGcodeNumber(dy)}',
      if (dz != 0) 'Z${formatGcodeNumber(dz)}',
    ];
    if (axes.isEmpty) return null;
    final feed = math.max(1, (jogSpeedFor(dx, dy, dz) * 60).round());
    return '\$J=G91 G21 ${axes.join(' ')} F$feed';
  }

  void homeAll();
  void setOrigin();
  void startJob(SvgDocument document);
  void startLines(List<String> lines);
  void pauseJob();
  void resumeJob();
  void stopJob();
}
