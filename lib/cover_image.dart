import 'dart:io';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';

/// A square cover: [url], else [fallbackUrl] when it fails (a slow or broken
/// episode image falls back to the podcast's), else [placeholder].
/// A url that is a local path (a local file's own cover) loads from disk.
class CoverImage extends StatelessWidget {
  final String url;
  final String fallbackUrl;
  final double size;
  final Widget placeholder;

  /// Shown while loading; [placeholder] when null.
  final Widget? loading;

  const CoverImage({
    super.key,
    required this.url,
    this.fallbackUrl = '',
    required this.size,
    required this.placeholder,
    this.loading,
  });

  static bool isLocal(String url) => url.startsWith('/');

  @override
  Widget build(BuildContext context) {
    // Decoded at the size it shows, not the 1400px+ feeds hand out.
    final px = (size * MediaQuery.devicePixelRatioOf(context)).round();
    Widget one(String src, Widget Function() onError) {
      if (src.isEmpty) return onError();
      if (isLocal(src)) {
        return Image.file(
          File(src),
          width: size, height: size, fit: BoxFit.cover,
          cacheWidth: px,
          gaplessPlayback: true,
          errorBuilder: (_, __, ___) => onError(),
        );
      }
      return CachedNetworkImage(
        imageUrl: src,
        width: size, height: size, fit: BoxFit.cover,
        memCacheWidth: px,
        placeholder: (_, __) => loading ?? placeholder,
        errorWidget: (_, __, ___) => onError(),
      );
    }

    final fallback = fallbackUrl != url ? fallbackUrl : '';
    return one(url, () => one(fallback, () => placeholder));
  }
}

/// The local files' own cover, for a file without one of its own: an audio
/// file on the theme's colour, plainly not a cover still loading. Fills its
/// box when [size] is null.
class LocalCover extends StatelessWidget {
  final double? size;
  final double iconSize;
  const LocalCover({super.key, this.size, this.iconSize = 28});

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Container(
      width: size, height: size,
      color: cs.primaryContainer,
      alignment: Alignment.center,
      child: Icon(Icons.audio_file_rounded,
          size: iconSize, color: cs.onPrimaryContainer),
    );
  }
}
