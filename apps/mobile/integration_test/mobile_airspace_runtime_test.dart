import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';

const _channel = MethodChannel('brandyfly_native');

// Android only: for a test APK intentionally missing libbrandyfly_airspace.so.
const _expectAndroidLibraryUnavailable = bool.fromEnvironment(
  'EXPECT_AIRSPACE_LIBRARY_UNAVAILABLE',
);

const _west = '''
AC R
AN Nearby West
AL 100 M MSL
AH 1000 M MSL
DP -0.01 -0.02
DP -0.01 -0.003
DP 0.01 -0.003
DP 0.01 -0.02
''';
const _east = '''
AC CTR
AN Ahead East
AL 100 M MSL
AH 1000 M MSL
DP -0.01 0.012
DP -0.01 0.026
DP 0.01 0.026
DP 0.01 0.012
''';
const _broken = '''
AC R
AN Broken
AL 100 M MSL
AH 1000 M MSL
DP invalid
''';

const _westIdentity = {
  'id': 'nearby_west-1',
  'displayName': 'Nearby West',
  'classLabel': 'Restricted',
};
const _eastIdentity = {
  'id': 'ahead_east-1',
  'displayName': 'Ahead East',
  'classLabel': 'CTR',
};

const _insideWest = <String, Object?>{
  'latitude': 0.0,
  'longitude': -0.01,
  'altitudeM': 800.0,
  'altitudeReference': 'MSL',
  'trackHeadingDeg': 90.0,
  'groundspeedMps': 10.0,
  'glideRatio': 10.0,
};

typedef _Reply = Map<Object?, Object?>;

Future<_Reply> _call(String method, [Object? arguments]) async =>
    (await _channel.invokeMapMethod<Object?, Object?>(method, arguments))!;

Future<Object?> _replace(String? openAir) async => (await _call(
  'airspaceRuntimeReplaceOpenAir',
  openAir == null ? null : Uint8List.fromList(utf8.encode(openAir)),
))['status'];

_Reply _proximity(_Reply result) => result['proximity'] as _Reply;
_Reply _projection(_Reply result) => result['projection'] as _Reply;

void _expectUnavailable(_Reply result, {required String reason}) {
  expect(_proximity(result), {
    'available': false,
    'alertLevel': null,
    'candidate': null,
  }, reason: reason);
  expect(_projection(result), {
    'status': 'UNAVAILABLE',
    'intersection': null,
  }, reason: reason);
}

void _expectInside(_Reply proximity, Map<String, String> identity) {
  expect(proximity['available'], isTrue);
  expect(proximity['alertLevel'], 'VIOLATION');
  final candidate = proximity['candidate'] as _Reply;
  expect(candidate['index'], 1);
  expect(candidate['identity'], identity);
  expect(candidate['insideHorizontal'], isTrue);
  expect(candidate['insideVertical'], isTrue);
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  // Do not start the app or mock its channel: use the registered native plugin.
  testWidgets('Mobile production airspace runtime lifecycle', (_) async {
    var timestampMs = 1700000000000;
    Future<_Reply> evaluate([Map<String, Object?> input = _insideWest]) =>
        _call('airspaceRuntimeEvaluate', {
          ...input,
          'timestampMs': timestampMs += 1000,
        });

    final beforeOpen = await evaluate();
    expect(beforeOpen, containsPair('datasetGeneration', null));
    _expectUnavailable(beforeOpen, reason: 'evaluator not opened');

    final opened = await _call('airspaceRuntimeOpen');
    if (Platform.isAndroid && _expectAndroidLibraryUnavailable) {
      expect(opened['status'], 'UNAVAILABLE');
      expect(await _replace(_west), 'UNAVAILABLE');
      final noEvaluator = await evaluate();
      expect(noEvaluator, containsPair('datasetGeneration', null));
      _expectUnavailable(noEvaluator, reason: 'evaluator failed to open');
      return;
    }

    expect(opened['status'], 'AVAILABLE');
    final unloaded = await evaluate();
    _expectUnavailable(unloaded, reason: 'open evaluator with no dataset');
    expect(unloaded['datasetGeneration'], isA<int>());

    expect(await _replace('$_west$_east'), 'LOADED');
    final inside = await evaluate();
    final initialGeneration = inside['datasetGeneration'] as int;
    expect(initialGeneration, isNot(unloaded['datasetGeneration']));
    _expectInside(_proximity(inside), _westIdentity);

    for (final field in [
      'latitude',
      'longitude',
      'altitudeM',
      'altitudeReference',
    ]) {
      final missing = await evaluate({..._insideWest}..remove(field));
      expect(missing['datasetGeneration'], initialGeneration);
      _expectUnavailable(missing, reason: 'missing $field');
    }

    // At (0, 0), west is close enough to warn; the eastbound path hits east.
    final between = {..._insideWest, 'longitude': 0.0};
    final approach = await evaluate(between);
    expect(approach['datasetGeneration'], initialGeneration);
    final current = _proximity(approach);
    expect(current['available'], isTrue);
    expect(current['alertLevel'], 'WARNING');
    expect((current['candidate'] as _Reply)['identity'], _westIdentity);
    final projection = _projection(approach);
    expect(projection['status'], 'INTERSECTION');
    final hit = projection['intersection'] as _Reply;
    expect(hit['index'], 2);
    expect(hit['identity'], {..._eastIdentity, 'id': 'ahead_east-2'});
    final entryDistance = hit['entryDistanceM'] as num;
    expect(entryDistance, greaterThan(0));
    expect(hit['timeToEntryS'], closeTo(entryDistance / 10, 0.001));

    for (final field in ['trackHeadingDeg', 'groundspeedMps', 'glideRatio']) {
      final noMotionInput = await evaluate({...between}..remove(field));
      expect(_proximity(noMotionInput), current, reason: 'missing $field');
      expect(_projection(noMotionInput), {
        'status': 'UNAVAILABLE',
        'intersection': null,
      }, reason: 'missing $field');
    }

    final farAway = await evaluate({..._insideWest, 'latitude': 1.0});
    expect(farAway['datasetGeneration'], initialGeneration);
    expect(_proximity(farAway), {
      'available': true,
      'alertLevel': 'CLEAR',
      'candidate': null,
    });
    expect(_projection(farAway), {
      'status': 'NO_INTERSECTION',
      'intersection': null,
    });

    // Both datasets have a candidate at index 1, but its identity changes.
    final insideEast = {..._insideWest, 'longitude': 0.02};
    var generation = initialGeneration;
    for (final (selection, status) in [
      ('$_east$_broken', 'REJECTED'),
      (null, 'UNAVAILABLE'),
    ]) {
      expect(await _replace(_east), 'LOADED');
      final replacement = await evaluate(insideEast);
      final replacementGeneration = replacement['datasetGeneration'] as int;
      expect(replacementGeneration, isNot(generation));
      _expectInside(_proximity(replacement), _eastIdentity);

      expect(await _replace(selection), status);
      final invalidated = await evaluate(insideEast);
      generation = invalidated['datasetGeneration'] as int;
      expect(generation, isNot(replacementGeneration));
      _expectUnavailable(invalidated, reason: 'replacement returned $status');
    }

    expect(await _replace(_east), 'LOADED');
    final reloaded = await evaluate(insideEast);
    _expectInside(_proximity(reloaded), _eastIdentity);
    expect((await _call('airspaceRuntimeClear'))['status'], 'CLEARED');
    final cleared = await evaluate(insideEast);
    expect(cleared['datasetGeneration'], isA<int>());
    expect(cleared['datasetGeneration'], isNot(reloaded['datasetGeneration']));
    _expectUnavailable(cleared, reason: 'dataset cleared');
  }, skip: !Platform.isAndroid && !Platform.isIOS);
}
