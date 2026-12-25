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

import 'dart:async';

import 'package:dan_xi/common/constant.dart';
import 'package:dan_xi/generated/l10n.dart';
import 'package:dan_xi/page/dashboard/bus.dart';
import 'package:dan_xi/provider/settings_provider.dart';
import 'package:dan_xi/repository/fdu/bus_repository.dart';
import 'package:dan_xi/util/campus_location.dart';
import 'package:dan_xi/util/shared_preferences.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:geolocator_platform_interface/geolocator_platform_interface.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

Position _position(
  double latitude,
  double longitude, {
  double accuracy = 2000,
}) {
  return Position(
    latitude: latitude,
    longitude: longitude,
    timestamp: DateTime.now(),
    accuracy: accuracy,
    altitude: 0,
    altitudeAccuracy: 0,
    heading: 0,
    headingAccuracy: 0,
    speed: 0,
    speedAccuracy: 0,
  );
}

class _BusRepository extends Fake implements FudanBusRepository {
  @override
  Future<List<BusScheduleItem>> loadBusList({bool holiday = false}) async => [];
}

class _Geolocator extends GeolocatorPlatform {
  var permission = LocationPermission.whileInUse;
  var requests = 0;
  var checks = 0;
  var fixes = 0;
  var enabled = true;
  late final position = Completer<Position>();

  @override
  Future<LocationPermission> checkPermission() async {
    checks++;
    return permission;
  }

  @override
  Future<LocationPermission> requestPermission() async {
    requests++;
    return permission;
  }

  @override
  Future<bool> isLocationServiceEnabled() async => enabled;

  @override
  Future<Position> getCurrentPosition({LocationSettings? locationSettings}) {
    fixes++;
    expect(
      locationSettings?.accuracy,
      anyOf(LocationAccuracy.low, LocationAccuracy.reduced),
    );
    expect(locationSettings?.timeLimit, isNotNull);
    return position.future;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('recognizes nearby points on all four campuses', () {
    expect(
      CampusLocation.campusAt(_position(31.298, 121.504)),
      Campus.HANDAN_CAMPUS,
    );
    expect(
      CampusLocation.campusAt(_position(31.199, 121.447)),
      Campus.FENGLIN_CAMPUS,
    );
    expect(
      CampusLocation.campusAt(_position(31.341, 121.506)),
      Campus.JIANGWAN_CAMPUS,
    );
    expect(
      CampusLocation.campusAt(_position(31.190, 121.590)),
      Campus.ZHANGJIANG_CAMPUS,
    );
  });

  test('rejects distant, ambiguous and unreliable fixes', () {
    expect(CampusLocation.campusAt(_position(31.23, 121.47)), isNull);
    expect(CampusLocation.campusAt(_position(31.316, 121.501)), isNull);
    expect(
      CampusLocation.campusAt(_position(31.302, 121.501, accuracy: 6000)),
      isNull,
    );
    expect(
      CampusLocation.campusAt(_position(31.302, 121.501, accuracy: 0)),
      isNull,
    );
  });

  group('campus preference', () {
    final settings = SettingsProvider.getInstance();
    const channel = MethodChannel(
      'plugins.it_nomads.com/flutter_secure_storage',
    );
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    final originalPlatform = GeolocatorPlatform.instance;
    late _Geolocator location;

    setUp(() async {
      location = _Geolocator();
      GeolocatorPlatform.instance = location;
      SharedPreferences.setMockInitialValues({});
      messenger.setMockMethodCallHandler(
        channel,
        (call) async => call.method == 'read' ? '0123456789abcdef' : null,
      );
      XSharedPreferences.resetForTesting(isAndroid: false);
      settings.preferences = await XSharedPreferences.getInstance();
      settings.campus = Campus.FENGLIN_CAMPUS;
    });

    tearDown(() {
      GeolocatorPlatform.instance = originalPlatform;
      settings.preferences = null;
      XSharedPreferences.resetForTesting();
      messenger.setMockMethodCallHandler(channel, null);
    });

    test('only an explicit opt-in can prompt for permission', () async {
      await settings.refreshCampus();
      expect(location.checks, 0);
      location.permission = LocationPermission.denied;
      expect(await CampusLocation.hasPermission(request: true), isFalse);
      expect(location.requests, 1);
      settings.autoDetectCampus = true;
      await settings.refreshCampus();
      expect(location.requests, 1);
      expect(location.fixes, 0);
      expect(settings.campus, Campus.FENGLIN_CAMPUS);
    });

    test(
      'coalesces resumes, persists the result and keeps the manual campus',
      () async {
        settings.autoDetectCampus = true;
        location.position.complete(_position(31.340, 121.501));
        await Future.wait([settings.refreshCampus(), settings.refreshCampus()]);
        expect(settings.campus, Campus.JIANGWAN_CAMPUS);

        XSharedPreferences.resetForTesting(isAndroid: false);
        settings.preferences = await XSharedPreferences.getInstance();
        await settings.refreshCampus();
        expect(location.fixes, 1);
        expect(settings.campus, Campus.JIANGWAN_CAMPUS);

        await settings.preferences!.setInt(
          SettingsProvider.KEY_LAST_CAMPUS_CHECK,
          DateTime.now()
              .subtract(const Duration(minutes: 20))
              .millisecondsSinceEpoch,
        );
        location.enabled = false;
        await settings.refreshCampus();
        await settings.refreshCampus();
        expect(location.checks, 2);
        expect(settings.campus, Campus.FENGLIN_CAMPUS);
      },
    );

    test('turning detection off restores the manual campus', () async {
      settings.autoDetectCampus = true;
      location.position.complete(_position(31.340, 121.501));
      await settings.refreshCampus();
      settings.autoDetectCampus = false;
      expect(settings.campus, Campus.FENGLIN_CAMPUS);
      settings.autoDetectCampus = true;
      await settings.refreshCampus();
      expect(location.fixes, 1);
      expect(settings.campus, Campus.JIANGWAN_CAMPUS);
    });

    test('a timeout cannot extend a stale fix or cause a retry loop', () async {
      await settings.preferences!.setString(
        SettingsProvider.KEY_DETECTED_CAMPUS,
        Campus.JIANGWAN_CAMPUS.toString(),
      );
      settings.autoDetectCampus = true;
      final pending = settings.refreshCampus();
      await Future<void>.delayed(Duration.zero);
      expect(settings.campus, Campus.FENGLIN_CAMPUS);
      settings.autoDetectCampus = false;
      settings.autoDetectCampus = true;
      expect(settings.refreshCampus(), same(pending));
      location.position.completeError(TimeoutException('No location'));
      await pending;
      await settings.refreshCampus();
      expect(location.fixes, 1);
      expect(settings.campus, Campus.FENGLIN_CAMPUS);
    });

    test('a late fix cannot override a manual choice', () async {
      settings.autoDetectCampus = true;
      final pending = settings.refreshCampus();
      await Future<void>.delayed(Duration.zero);
      expect(location.fixes, 1);
      settings.campus = Campus.ZHANGJIANG_CAMPUS;
      location.position.complete(_position(31.340, 121.501));
      await pending;
      expect(settings.autoDetectCampus, isFalse);
      expect(settings.campus, Campus.ZHANGJIANG_CAMPUS);
    });

    testWidgets(
      'the bus page follows campus changes until the route is edited',
      (tester) async {
        await tester.pumpWidget(
          ChangeNotifierProvider.value(
            value: settings,
            child: MaterialApp(
              localizationsDelegates: const [S.delegate],
              home: BusPage(
                repository: _BusRepository(),
                arguments: const {
                  'dataIsHoliday': false,
                  'busList': <BusScheduleItem>[],
                },
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        Iterable<Campus?> route() => tester
            .widgetList<DropdownButton<Campus>>(
              find.byType(DropdownButton<Campus>),
            )
            .map((button) => button.value);
        expect(route(), [Campus.HANDAN_CAMPUS, Campus.FENGLIN_CAMPUS]);
        settings.autoDetectCampus = true;
        location.position.complete(_position(31.340, 121.501));
        await settings.refreshCampus();
        await tester.pumpAndSettle();
        expect(route(), [Campus.HANDAN_CAMPUS, Campus.JIANGWAN_CAMPUS]);
        await tester.tap(find.byIcon(Icons.swap_vert));
        await tester.pumpAndSettle();
        settings.autoDetectCampus = false;
        await tester.pumpAndSettle();
        expect(route(), [Campus.JIANGWAN_CAMPUS, Campus.HANDAN_CAMPUS]);
      },
    );
  });
}
