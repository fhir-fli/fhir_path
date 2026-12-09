import 'package:fhir_node/fhir_node.dart';
import 'package:fhir_path/fhir_path.dart';
import 'package:test/test.dart';

FhirNode _valueSet(String url, {String? id, String? version}) =>
    JsonNode.resource({
      'resourceType': 'ValueSet',
      if (id != null) 'id': id,
      'url': url,
      if (version != null) 'version': version,
    });

void main() {
  test('the unversioned url gives the latest version held', () async {
    final cache = CanonicalResourceCache()
      ..see(_valueSet('http://x/vs', id: 'a', version: '1.0.0'))
      ..see(_valueSet('http://x/vs', id: 'b', version: '2.0.0'))
      ..see(_valueSet('http://x/vs-other', id: 'c', version: '9.0.0'));
    final latest = await cache.getCanonicalResource('http://x/vs');
    expect(latest?.getChildByName('id')?.primitiveValue, 'b');
    final one = await cache.getCanonicalResource('http://x/vs', '1.0.0');
    expect(one?.getChildByName('id')?.primitiveValue, 'a');
  });

  test('replacing by id moves the latest back', () async {
    final cache = CanonicalResourceCache(enforceUniqueId: true)
      ..see(_valueSet('http://x/vs', id: 'a', version: '1.0.0'))
      ..see(_valueSet('http://x/vs', id: 'b', version: '2.0.0'))
      // Same id as the 2.0.0 one, now under another url: 2.0.0 is dropped.
      ..see(_valueSet('http://x/elsewhere', id: 'b', version: '3.0.0'));
    final latest = await cache.getCanonicalResource('http://x/vs');
    expect(latest?.getChildByName('id')?.primitiveValue, 'a');
    expect(await cache.getCanonicalResource('http://x/vs', '2.0.0'), isNull);
  });

  test('loading a package-sized set takes time in step with its size',
      () async {
    // A terminology package holds about 4,000 resources and an IG with its
    // dependencies 60,000. Each insert used to scan every key in the cache,
    // so a load grew with the square of its size (minutes at 60,000).
    final cache = CanonicalResourceCache();
    final clock = Stopwatch()..start();
    for (var i = 0; i < 60000; i++) {
      cache.see(_valueSet('http://x/vs$i', id: 'v$i', version: '1.0.0'));
    }
    expect(clock.elapsed, lessThan(const Duration(seconds: 10)));
    expect(
      (await cache.getCanonicalResource('http://x/vs59999'))
          ?.getChildByName('id')
          ?.primitiveValue,
      'v59999',
    );
  });
}
