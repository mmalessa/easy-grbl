import '../models/speed_unit.dart';

/// Settings shared by every working mode.
class CommonSettings {
  final int defaultBaudRate;
  final SpeedUnit speedUnit;

  /// Manual (jog) travel speeds in mm/s.
  final double jogSpeedXy;
  final double jogSpeedZ;

  const CommonSettings({
    this.defaultBaudRate = 115200,
    this.speedUnit = SpeedUnit.mmPerSec,
    this.jogSpeedXy = 50.0,
    this.jogSpeedZ = 5.0,
  });

  CommonSettings copyWith({
    int? defaultBaudRate,
    SpeedUnit? speedUnit,
    double? jogSpeedXy,
    double? jogSpeedZ,
  }) =>
      CommonSettings(
        defaultBaudRate: defaultBaudRate ?? this.defaultBaudRate,
        speedUnit: speedUnit ?? this.speedUnit,
        jogSpeedXy: jogSpeedXy ?? this.jogSpeedXy,
        jogSpeedZ: jogSpeedZ ?? this.jogSpeedZ,
      );

  Map<String, Object> toMap() => {
        'defaultBaudRate': defaultBaudRate,
        'speedUnit': speedUnit.name,
        'jogSpeedXy': jogSpeedXy,
        'jogSpeedZ': jogSpeedZ,
      };

  factory CommonSettings.fromMap(Map<String, Object?> map) => CommonSettings(
        defaultBaudRate: map['defaultBaudRate'] as int? ?? 115200,
        speedUnit: SpeedUnit.values.firstWhere(
          (u) => u.name == map['speedUnit'],
          orElse: () => SpeedUnit.mmPerSec,
        ),
        jogSpeedXy: map['jogSpeedXy'] as double? ?? 50.0,
        jogSpeedZ: map['jogSpeedZ'] as double? ?? 5.0,
      );
}
