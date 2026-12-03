// lib/html_utils.dart
//
// Shared HTML-to-text conversion and rich text rendering used by the player
// bottom sheet (show notes) and the podcast header (description).

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

// ── HTML → plain text ─────────────────────────────────────────────────────────

final htmlUrlRe = RegExp(
  r'(?:https?://[^\s\)<>\]"]+|www\.[^\s\)<>\]"]+|[a-zA-Z0-9][-a-zA-Z0-9.]+\.[a-zA-Z]{2,}/[^\s\)<>\]"]*)',
  caseSensitive: false,
);

String htmlToText(String html) {
  var t = html;

  // 0. Remove entire <style> and <script> blocks
  t = t.replaceAll(RegExp(r'<style\b[^>]*>.*?</style>', caseSensitive: false, dotAll: true), '');
  t = t.replaceAll(RegExp(r'<script\b[^>]*>.*?</script>', caseSensitive: false, dotAll: true), '');

  // 1. Preserve links: <a href="URL">label</a> => "label (URL)" or just "URL"
  t = t.replaceAllMapped(
    RegExp(r"""<a\b[^>]*\bhref=['"]([^'"]+)['"][^>]*>(.*?)</a>""",
        caseSensitive: false, dotAll: true),
    (m) {
      final url = m.group(1) ?? '';
      final label = m.group(2)!.replaceAll(RegExp(r'<[^>]*>'), '').trim();
      if (label.isEmpty || label == url) return url;
      return '$label ($url)';
    },
  );

  // 2. Block-level elements => line breaks
  t = t
    .replaceAll(RegExp(r'<br\s*/?>', caseSensitive: false), '\n')
    .replaceAll(RegExp(r'</?p[^>]*>', caseSensitive: false), '\n')
    .replaceAll(RegExp(r'</?div[^>]*>', caseSensitive: false), '\n')
    .replaceAll(RegExp(r'</?section[^>]*>', caseSensitive: false), '\n')
    .replaceAll(RegExp(r'</?article[^>]*>', caseSensitive: false), '\n')
    .replaceAll(RegExp(r'</?blockquote[^>]*>', caseSensitive: false), '\n')
    .replaceAll(RegExp(r'<hr[^>]*/?>', caseSensitive: false), '\n')
    .replaceAll(RegExp(r'<h[1-6][^>]*>', caseSensitive: false), '\n')
    .replaceAll(RegExp(r'</h[1-6]>', caseSensitive: false), '\n')
    .replaceAll(RegExp(r'<li[^>]*>', caseSensitive: false), '\n• ')
    .replaceAll(RegExp(r'</li>', caseSensitive: false), '')
    .replaceAll(RegExp(r'</?[uod]l[^>]*>', caseSensitive: false), '\n')
    .replaceAll(RegExp(r'</tr>', caseSensitive: false), '\n')
    .replaceAll(RegExp(r'<t[dh][^>]*>', caseSensitive: false), '\t');

  // 3. Strip all remaining tags
  t = t.replaceAll(RegExp(r'<[^>]*>'), '');

  // 4. Named HTML entities
  t = t
    .replaceAll('&amp;', '&')
    .replaceAll('&lt;', '<')
    .replaceAll('&gt;', '>')
    .replaceAll('&quot;', '"')
    .replaceAll('&#39;', "'")
    .replaceAll('&apos;', "'")
    .replaceAll('&nbsp;', ' ')
    .replaceAll('&mdash;', '—')
    .replaceAll('&ndash;', '–')
    .replaceAll('&hellip;', '…')
    .replaceAll('&laquo;', '«')
    .replaceAll('&raquo;', '»')
    .replaceAll('&bull;', '•')
    .replaceAll('&middot;', '·')
    .replaceAll('&copy;', '©')
    .replaceAll('&reg;', '®')
    .replaceAll('&trade;', '™')
    .replaceAll('&rsquo;', '’')
    .replaceAll('&lsquo;', '‘')
    .replaceAll('&rdquo;', '”')
    .replaceAll('&ldquo;', '“')
    .replaceAll('&sbquo;', '‚')
    .replaceAll('&bdquo;', '„')
    .replaceAll('&euro;', '€')
    .replaceAll('&pound;', '£')
    .replaceAll('&yen;', '¥')
    .replaceAll('&cent;', '¢')
    .replaceAll('&auml;', 'ä')
    .replaceAll('&ouml;', 'ö')
    .replaceAll('&uuml;', 'ü')
    .replaceAll('&Auml;', 'Ä')
    .replaceAll('&Ouml;', 'Ö')
    .replaceAll('&Uuml;', 'Ü')
    .replaceAll('&szlig;', 'ß')
    .replaceAll('&eacute;', 'é')
    .replaceAll('&egrave;', 'è')
    .replaceAll('&ecirc;', 'ê')
    .replaceAll('&agrave;', 'à')
    .replaceAll('&aacute;', 'á')
    .replaceAll('&acirc;', 'â')
    .replaceAll('&iacute;', 'í')
    .replaceAll('&oacute;', 'ó')
    .replaceAll('&ntilde;', 'ñ')
    .replaceAll('&ccedil;', 'ç');

  // 5. Numeric entities &#NNN; and &#xHHH;
  t = t.replaceAllMapped(RegExp(r'&#x([0-9a-fA-F]+);'), (m) {
    try { return String.fromCharCode(int.parse(m.group(1)!, radix: 16)); }
    catch (_) { return ''; }
  });
  t = t.replaceAllMapped(RegExp(r'&#([0-9]+);'), (m) {
    try { return String.fromCharCode(int.parse(m.group(1)!)); }
    catch (_) { return ''; }
  });

  // 5b. Second pass for double-encoded ampersands
  t = t.replaceAll('&amp;', '&');

  // 6. Collapse whitespace
  t = t
    .replaceAll(RegExp(r'[^\S\n]+'), ' ')
    .replaceAll(RegExp(r'\n +'), '\n')
    .replaceAll(RegExp(r' +\n'), '\n')
    .replaceAll(RegExp(r'\n{3,}'), '\n\n')
    .trim();

  return t;
}

// ── Rich text renderer with clickable links ───────────────────────────────────

// A time in the notes, "12:34" or "1:02:03", not part of a longer number or
// a time of day ("20:15 Uhr", "8:30 pm").
final _notesTime = RegExp(
    r'(?<![\d:.])(?:(\d{1,2}):)?(\d{1,3}):(\d{2})(?![\d:]|\s?(?:[Uu]hr|[ap]\.?m\b|[AP]\.?M\b|h\b))');

/// The time [m] (a [_notesTime] match) stands for; null when it can't be one.
Duration? _notesTimeOf(RegExpMatch m) {
  final h = int.parse(m.group(1) ?? '0');
  final min = int.parse(m.group(2)!);
  final sec = int.parse(m.group(3)!);
  if (sec >= 60 || (m.group(1) != null && min >= 60)) return null;
  return Duration(hours: h, minutes: min, seconds: sec);
}

class ShowNotes extends StatefulWidget {
  final String description;
  final ColorScheme cs;

  /// When set, times in the notes ("(12:34) Title") are links that seek there.
  final ValueChanged<Duration>? onSeek;
  const ShowNotes(
      {super.key, required this.description, required this.cs, this.onSeek});

  @override
  State<ShowNotes> createState() => _ShowNotesState();
}

class _ShowNotesState extends State<ShowNotes> {
  List<TapGestureRecognizer> _recognizers = [];
  List<InlineSpan> _spans = [];

  void _buildSpans() {
    for (final r in _recognizers) { r.dispose(); }
    _recognizers = [];

    final text = htmlToText(widget.description);
    final newSpans = <InlineSpan>[];
    final link = TextStyle(
      color: widget.cs.primary,
      decoration: TextDecoration.underline,
      decorationColor: widget.cs.primary,
    );
    InlineSpan linked(String label, VoidCallback onTap) {
      final rec = TapGestureRecognizer()..onTap = onTap;
      _recognizers.add(rec);
      return TextSpan(text: label, style: link, recognizer: rec);
    }

    // Plain text between links: its times seek, when the notes can.
    final onSeek = widget.onSeek;
    void plain(String part) {
      if (part.isEmpty) return;
      var at = 0;
      if (onSeek != null) {
        for (final m in _notesTime.allMatches(part)) {
          final time = _notesTimeOf(m);
          if (time == null) continue;
          if (m.start > at) {
            newSpans.add(TextSpan(text: part.substring(at, m.start)));
          }
          newSpans.add(linked(m.group(0)!, () => onSeek(time)));
          at = m.end;
        }
      }
      if (at < part.length) newSpans.add(TextSpan(text: part.substring(at)));
    }

    var lastEnd = 0;
    for (final m in htmlUrlRe.allMatches(text)) {
      plain(text.substring(lastEnd, m.start));
      final url = m.group(0)!;
      final uriStr = url.startsWith('http') ? url : 'https://$url';
      newSpans.add(linked(url, () => launchUrl(Uri.parse(uriStr),
          mode: LaunchMode.externalApplication)));
      lastEnd = m.end;
    }
    plain(text.substring(lastEnd));
    _spans = newSpans;
  }

  @override
  void initState() {
    super.initState();
    _buildSpans();
  }

  @override
  void didUpdateWidget(ShowNotes old) {
    super.didUpdateWidget(old);
    if (old.description != widget.description || old.cs != widget.cs ||
        (old.onSeek == null) != (widget.onSeek == null)) {
      _buildSpans();
    }
  }

  @override
  void dispose() {
    for (final r in _recognizers) { r.dispose(); }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return SelectionArea(
      child: Text.rich(
        TextSpan(
          style: TextStyle(
            fontSize: 13,
            color: widget.cs.onSurfaceVariant,
            height: 1.6,
          ),
          children: _spans,
        ),
      ),
    );
  }
}
