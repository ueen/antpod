import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:drift/drift.dart' show Value;
import 'package:file_selector/file_selector.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import 'app_database.dart';
import 'download_service.dart';
import 'file_chapters.dart';

/// Audio files from the phone, played like downloaded episodes of a temp
/// feed ([AppDatabase.localFeed]): moved next to the downloads, titled from
/// their tags, gone again once finished and cleaned up like any download.
/// Video files too, for their sound only.
class LocalFiles {
  static const extensions = [
    'mp3', 'm4a', 'm4b', 'aac', 'ogg', 'oga', 'opus', 'flac', 'wav',
    'mp4', 'm4v', 'mov', 'mkv', 'webm',
  ];

  /// Lets the user pick audio files and adds them; the new episodes, in the
  /// order picked; null when cancelled. [onAdding] once they're picked,
  /// before the copying, which takes a while for an audiobook.
  static Future<List<Episode>?> pick(AppDatabase db, String feedTitle,
      {void Function()? onAdding}) async {
    final added = <Episode>[];
    if (Platform.isAndroid) {
      // Not file_selector: it reads the whole file into memory first.
      final uris = await _files.invokeListMethod<String>(
          'pickAudio', {'extensions': extensions});
      if (uris == null) return null;
      if (uris.isNotEmpty) onAdding?.call();
      for (final u in uris) {
        final ep = await open(db, Uri.parse(u), feedTitle: feedTitle);
        if (ep != null) added.add(ep);
      }
      return added;
    }
    final files = await openFiles(acceptedTypeGroups: [
      const XTypeGroup(
        label: 'audio',
        extensions: extensions,
        mimeTypes: ['audio/*', 'video/*'],
        // Not public.movie: AVPlayer plays no Matroska or WebM.
        uniformTypeIdentifiers: [
          'public.audio', 'public.mpeg-4', 'com.apple.m4v-video',
          'com.apple.quicktime-movie',
        ],
      ),
    ]);
    if (files.isEmpty) return null;
    onAdding?.call();
    for (final f in files) {
      final ep = await add(db, f.path, name: f.name, feedTitle: feedTitle);
      if (ep != null) added.add(ep);
    }
    return added;
  }

  static const _files = MethodChannel('antpod/files');

  /// A file another app opened with antpod: a content:// one is copied into
  /// the cache by the platform first (under its own name, for the
  /// extension), then added like a picked one.
  static Future<Episode?> open(AppDatabase db, Uri uri,
      {required String feedTitle}) async {
    try {
      final path = uri.scheme == 'file'
          ? uri.toFilePath()
          : await _files.invokeMethod<String>('copyUri', {'uri': '$uri'});
      if (path == null) return null;
      return add(db, path, feedTitle: feedTitle);
    } catch (_) {
      return null;
    }
  }

  /// Adds the file at [source] (a copy the picker or an "open with" made in
  /// the cache is moved, anything else copied). The same file again finds
  /// its earlier episode, position and all. Null when it can't be read.
  static Future<Episode?> add(
    AppDatabase db,
    String source, {
    String? name,
    required String feedTitle,
  }) async {
    final src = File(source);
    if (!await src.exists()) return null;
    final temp = await _isTemp(source);
    try {
      final id = 'local:${await _fingerprint(src)}';
      final known = await db.getEpisode(id);
      if (known != null &&
          known.localPath != null &&
          File(known.localPath!).existsSync()) {
        if (temp && known.localPath != source) _delete(source);
        return known;
      }

      name ??= p.basename(source);
      var ext = p.extension(name).toLowerCase();
      if (ext.isEmpty) ext = '.mp3';
      final tags = await readFileTags(source);
      final title = (tags?.title.trim().isNotEmpty ?? false)
          ? tags!.title.trim()
          : p.basenameWithoutExtension(name);

      final docs = await getApplicationDocumentsDirectory();
      final dir = Directory(p.join(docs.path, 'episodes'));
      await dir.create(recursive: true);
      final base = p.withoutExtension(DownloadService.fileNameFor(id, title));
      final dest = p.join(dir.path, '$base$ext');
      if (dest != source) {
        if (temp) {
          try {
            await src.rename(dest);
            _dropFolder(source);
          } on FileSystemException {
            await src.copy(dest);
            _delete(source);
          }
        } else {
          await src.copy(dest);
        }
      }

      String? cover;
      if (tags?.cover != null && tags!.cover!.isNotEmpty) {
        cover = p.join(dir.path, '$base.jpg');
        try {
          await File(cover).writeAsBytes(tags.cover!);
        } catch (_) {
          cover = null;
        }
      }

      await db.insertTempPodcast(PodcastsCompanion.insert(
        id: AppDatabase.localFeed,
        title: feedTitle,
        description: '',
        imageUrl: '',
        feedUrl: AppDatabase.localFeed,
        author: '',
      ));
      final about = [
        if (tags != null && tags.artist.trim().isNotEmpty) tags.artist.trim(),
        if (tags != null && tags.album.trim().isNotEmpty) tags.album.trim(),
      ].join(' · ');
      await db.insertTempEpisodes([
        EpisodesCompanion.insert(
          id: id,
          podcastId: AppDatabase.localFeed,
          podcastTitle: feedTitle,
          podcastImageUrl: '',
          imageUrl: Value(cover),
          title: title,
          description: about,
          audioUrl: Uri.file(dest).toString(),
          publishDate: Value(DateTime.now()),
          isDownloaded: const Value(true),
          localPath: Value(dest),
        ),
      ]);
      return db.getEpisode(id);
    } catch (_) {
      if (temp) _delete(source);
      return null;
    }
  }

  /// Size and the first 64 KB: enough to tell files apart, quick on a big
  /// audiobook.
  static Future<String> _fingerprint(File f) async {
    final raf = await f.open();
    try {
      final len = await raf.length();
      final head = await raf.read(65536);
      final digest = sha1.convert([...'$len:'.codeUnits, ...head]);
      return digest.toString().substring(0, 16);
    } finally {
      await raf.close();
    }
  }

  static Future<bool> _isTemp(String path) async {
    try {
      final tmp = await getTemporaryDirectory();
      return p.isWithin(tmp.path, path);
    } catch (_) {
      return false;
    }
  }

  static void _delete(String path) {
    try {
      File(path).deleteSync();
    } catch (_) {}
    _dropFolder(path);
  }

  /// The picker and "open with" put each copy in a folder of its own.
  static void _dropFolder(String path) {
    try {
      final parent = File(path).parent;
      if (parent.listSync().isEmpty) parent.deleteSync();
    } catch (_) {}
  }
}
