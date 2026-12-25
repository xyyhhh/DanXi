/*
 *     Copyright (C) 2026  DanXi-Dev
 *
 *     This program is free software: you can redistribute it and/or modify
 *     it under the terms of the GNU General Public License as published by
 *     the Free Software Foundation, either version 3 of the License, or
 *     (at your option) any later version.
 *
 *     This program is distributed in the hope that it will be useful,
 *     but WITHOUT ANY WARRANTY; without even the implied warranty of
 *     MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
 *     GNU General Public License for more details.
 *
 *     You should have received a copy of the GNU General Public License
 *     along with this program.  If not, see <https://www.gnu.org/licenses/>.
 */

import 'package:dan_xi/common/constant.dart';
import 'package:dan_xi/util/platform_universal.dart';
import 'package:geolocator_platform_interface/geolocator_platform_interface.dart';

/// One foreground fix, reduced to a campus before it leaves this class.
class CampusLocation {
  // Approximate WGS84 reference points (latitude, longitude).
  // © OpenStreetMap contributors, https://www.openstreetmap.org/copyright
  static const _centers = {
    Campus.HANDAN_CAMPUS: (31.299526, 121.4991664), // Chairman Mao statue
    Campus.FENGLIN_CAMPUS: (31.1979, 121.4452),
    Campus.JIANGWAN_CAMPUS: (31.3387, 121.5021),
    Campus.ZHANGJIANG_CAMPUS: (31.1912, 121.5938),
  };

  /// Only the switch in Settings may prompt for permission.
  static Future<bool> hasPermission({bool request = false}) async {
    try {
      final locator = GeolocatorPlatform.instance;
      var permission = await locator.checkPermission();
      if (request && permission == LocationPermission.denied) {
        permission = await locator.requestPermission();
      }
      return permission == LocationPermission.whileInUse ||
          permission == LocationPermission.always;
    } on Exception {
      return false;
    }
  }

  static Future<Campus?> detect() async {
    try {
      final locator = GeolocatorPlatform.instance;
      if (!await hasPermission() || !await locator.isLocationServiceEnabled()) {
        return null;
      }
      final position = await locator.getCurrentPosition(
        locationSettings: LocationSettings(
          accuracy: PlatformX.isIOS
              ? LocationAccuracy.reduced
              : LocationAccuracy.low,
          timeLimit: const Duration(seconds: 30),
        ),
      );
      return campusAt(position);
    } on Exception {
      // Service disabled, permission revoked or a timeout.
      return null;
    }
  }

  static Campus? campusAt(Position position) {
    final accuracy = position.accuracy;
    if (!accuracy.isFinite || accuracy <= 0 || accuracy > 3000) return null;

    // Handan and Jiangwan are only about 4 km apart. Reject an estimate
    // near one campus if the uncertainty also reaches the other campus.
    Campus? match;
    for (final entry in _centers.entries) {
      final (latitude, longitude) = entry.value;
      final distance = GeolocatorPlatform.instance.distanceBetween(
        position.latitude,
        position.longitude,
        latitude,
        longitude,
      );
      if (distance <= 1800) {
        match = entry.key;
      } else if (distance <= accuracy + 800) {
        return null;
      }
    }
    return match;
  }
}
