import 'dart:async';

import 'package:antpod/podcast_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;

/// Fetches whose answers the test hands out, in the order they were started.
class FakeServer {
  final calls = <Completer<http.Response>>[];
  Future<http.Response> fetch() {
    final c = Completer<http.Response>();
    calls.add(c);
    return c.future;
  }

  void answer(int i, int status) =>
      calls[i].complete(http.Response('$status #$i', status));
}

const stagger = Duration(milliseconds: 40);
Future<void> wait([int staggers = 1]) =>
    Future.delayed(stagger * staggers + const Duration(milliseconds: 15));

void main() {
  test('a request started while the first stalls wins, and no more follow', () async {
    final s = FakeServer();
    final res = PodcastService.hedgedGet(s.fetch, stagger: stagger);
    expect(s.calls, hasLength(1));
    await wait();
    expect(s.calls, hasLength(2));
    s.answer(1, 200);
    expect((await res)!.body, '200 #1');
    await wait(2);
    expect(s.calls, hasLength(2));
    s.answer(0, 200); // the stalled one, late: ignored
  });

  test('a quick server error starts the next request at once', () async {
    final s = FakeServer();
    final res = PodcastService.hedgedGet(s.fetch, stagger: stagger);
    s.answer(0, 502);
    await Future<void>.delayed(Duration.zero);
    expect(s.calls, hasLength(2));
    s.answer(1, 200);
    expect((await res)!.statusCode, 200);
  });

  test('no more than the tries; all failing gives the last error, a 404 is an answer', () async {
    final s = FakeServer();
    final res = PodcastService.hedgedGet(s.fetch, stagger: stagger);
    s.answer(0, 504);
    await Future<void>.delayed(Duration.zero);
    s.calls[1].completeError(TimeoutException('stall'));
    await Future<void>.delayed(Duration.zero);
    expect(s.calls, hasLength(3));
    await wait(2);
    expect(s.calls, hasLength(3));
    s.answer(2, 503);
    expect((await res)!.statusCode, 503);

    final s2 = FakeServer();
    final res2 = PodcastService.hedgedGet(s2.fetch, stagger: stagger);
    s2.answer(0, 404);
    expect((await res2)!.statusCode, 404);
    expect(s2.calls, hasLength(1));
  });

  test('nothing answering gives null', () async {
    final s = FakeServer();
    final res = PodcastService.hedgedGet(s.fetch, stagger: stagger);
    await wait(2);
    for (final c in s.calls) {
      c.completeError(TimeoutException('stall'));
    }
    expect(await res, isNull);
  });
}
