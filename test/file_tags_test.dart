import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:antpod/file_chapters.dart';
import 'package:flutter_test/flutter_test.dart';

List<int> _u32(int v) => [v >> 24 & 255, v >> 16 & 255, v >> 8 & 255, v & 255];
List<int> _le32(int v) => [v & 255, v >> 8 & 255, v >> 16 & 255, v >> 24 & 255];

List<int> _id3Frame(String id, List<int> body) =>
    [...ascii.encode(id), ..._u32(body.length), 0, 0, ...body];

/// An ID3v2.3 tag of [frames] before a few bytes of "audio".
List<int> _id3(List<int> frames) {
  final size = frames.length;
  return [
    ...ascii.encode('ID3'), 3, 0, 0,
    size >> 21 & 127, size >> 14 & 127, size >> 7 & 127, size & 127,
    ...frames,
    0xFF, 0xFB, 0x90, 0x00, ...List.filled(64, 0),
  ];
}

List<int> _utf16(String s) {
  final out = <int>[0xFF, 0xFE];
  for (final c in s.codeUnits) {
    out..add(c & 255)..add(c >> 8);
  }
  return [...out, 0, 0];
}

final _jpeg = [0xFF, 0xD8, 0xFF, 0xE0, 1, 2, 3, 4, 0xFF, 0xD9];

void main() {
  late Directory dir;
  setUp(() => dir = Directory.systemTemp.createTempSync('tags'));
  tearDown(() => dir.deleteSync(recursive: true));

  Future<FileTags?> read(String name, List<int> bytes) async {
    final f = File('${dir.path}/$name')..writeAsBytesSync(bytes);
    return readFileTags(f.path);
  }

  test('ID3: title, artist in UTF-16, album and the cover', () async {
    final tags = await read('a.mp3', _id3([
      ..._id3Frame('TIT2', [0, ...latin1.encode('Folge 1')]),
      ..._id3Frame('TPE1', [1, ..._utf16('Zoë')]),
      ..._id3Frame('TALB', [3, ...utf8.encode('Hörbuch')]),
      ..._id3Frame('APIC', [
        0, ...ascii.encode('image/jpeg'), 0, 3, ...ascii.encode('cover'), 0,
        ..._jpeg,
      ]),
    ]));
    expect(tags, isNotNull);
    expect(tags!.title, 'Folge 1');
    expect(tags.artist, 'Zoë');
    expect(tags.album, 'Hörbuch');
    expect(tags.cover, _jpeg);
  });

  test('ID3: the album artist when there is no artist', () async {
    final tags = await read('b.mp3', _id3([
      ..._id3Frame('TPE2', [0, ...latin1.encode('Band')]),
    ]));
    expect(tags!.title, '');
    expect(tags.artist, 'Band');
    expect(tags.cover, isNull);
  });

  test('FLAC: Vorbis comments and the picture block', () async {
    List<int> entry(String s) => [..._le32(utf8.encode(s).length), ...utf8.encode(s)];
    final comments = [
      ..._le32(6), ...ascii.encode('vendor'), ..._le32(2),
      ...entry('title=Kapitel'), ...entry('ARTIST=Ana'),
    ];
    final picture = [
      ..._u32(3), ..._u32(10), ...ascii.encode('image/jpeg'), ..._u32(0),
      ..._u32(1), ..._u32(1), ..._u32(24), ..._u32(0),
      ..._u32(_jpeg.length), ..._jpeg,
    ];
    List<int> block(int type, List<int> body, {bool last = false}) =>
        [(last ? 0x80 : 0) | type, ..._u32(body.length).sublist(1), ...body];
    final tags = await read('c.flac', [
      ...ascii.encode('fLaC'),
      ...block(0, List.filled(34, 0)),
      ...block(4, comments),
      ...block(6, picture, last: true),
      ...List.filled(16, 0),
    ]);
    expect(tags!.title, 'Kapitel');
    expect(tags.artist, 'Ana');
    expect(tags.cover, _jpeg);
  });

  test('MP4 (m4b): iTunes title, album artist and album', () async {
    List<int> box(String type, List<int> body) =>
        [..._u32(8 + body.length), ...latin1.encode(type), ...body];
    List<int> item(String type, String text) =>
        box(type, box('data', [..._u32(1), ..._u32(0), ...utf8.encode(text)]));
    final tags = await read('e.m4b', [
      ...box('ftyp', [...ascii.encode('M4B '), ..._u32(0)]),
      ...box('moov', box('udta', box('meta', [
        ..._u32(0),
        ...box('hdlr', List.filled(25, 0)),
        ...box('ilst', [
          ...item('©nam', 'Kapitel eins'),
          ...item('aART', 'Erzählerin'),
          ...item('©alb', 'Das Buch'),
        ]),
      ]))),
      ...box('mdat', List.filled(32, 0)),
    ]);
    expect(tags!.title, 'Kapitel eins');
    expect(tags.artist, 'Erzählerin');
    expect(tags.album, 'Das Buch');
  });

  test('a file without tags this reads is null', () async {
    expect(await read('d.wav', Uint8List(64)), isNull);
  });
}
