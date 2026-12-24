import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';

import 'package:file_picker/file_picker.dart';
import 'package:http/http.dart' as http;

import 'package:fladder/providers/deluge_provider.dart';
import 'package:fladder/screens/deluge/library_tools.dart';
import 'package:fladder/screens/deluge/library_widgets.dart';

class _Upload {
  final PlatformFile file;
  final int size;

  /// Picked from an episode's own row, so there is nothing to choose.
  final bool fixed;
  Json? episode;
  String state = '';
  double? progress;
  bool running = false;
  bool done = false;
  bool tried = false;
  _Upload(this.file, this.size, {this.episode, this.fixed = false});

  bool get isSubtitle => file.name.toLowerCase().endsWith('.srt');
}

class _Stopped implements Exception {}

/// Your own .mkv, .mp4 or .srt files for one title: checked, streamed to the server, then filed by Sonarr / Radarr.
/// [onChanged] is called when something was added to the library.
class UploadPanel extends StatefulWidget {
  final DelugeApi api;
  final String kind;
  final Json item;
  final VoidCallback onChanged;
  const UploadPanel({required this.api, required this.kind, required this.item, required this.onChanged, super.key});

  @override
  State<UploadPanel> createState() => _UploadPanelState();
}

class _UploadPanelState extends State<UploadPanel> {
  List<Json> episodes = [];
  final uploads = <_Upload>[];
  bool loading = true;
  bool picking = false;

  bool get isShow => widget.kind == 'show';

  @override
  void initState() {
    super.initState();
    loadEpisodes();
  }

  @override
  void dispose() {
    // Android hands over a copy of each picked file: don't leave gigabytes behind.
    if (Platform.isAndroid || Platform.isIOS) FilePicker.clearTemporaryFiles().ignore();
    super.dispose();
  }

  Future<void> loadEpisodes() async {
    if (isShow) episodes = await widget.api.episodes(widget.item['id'] as int).catchError((_) => <Json>[]);
    if (mounted) setState(() => loading = false);
  }

  Future<void> pick([Json? episode]) async {
    setState(() => picking = true);
    try {
      // Android greys out types it has no name for (.srt on some phones), so it shows every file there; the server's
      // check refuses the wrong ones before anything is sent.
      final type = Platform.isAndroid ? FileType.any : FileType.custom;
      final extensions = Platform.isAndroid ? null : ['mkv', 'mp4', 'srt'];
      final files = episode == null
          ? await FilePicker.pickFiles(type: type, allowedExtensions: extensions)
          : [await FilePicker.pickFile(type: type, allowedExtensions: extensions)].nonNulls.toList();
      for (final file in files) {
        final size = await file.length() ?? 0;
        if (!mounted) return;
        if (episode != null) uploads.removeWhere((u) => u.fixed && u.episode == episode && !u.running);
        uploads.add(_Upload(file, size,
            episode: episode ?? (isShow ? guessEpisode(file.name, episodes) : null), fixed: episode != null));
      }
    } catch (e) {
      if (mounted) ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(content: Text(errorText(e))));
    } finally {
      if (mounted) setState(() => picking = false);
    }
  }

  void say(_Upload u, String text) {
    if (mounted) setState(() => u.state = text);
  }

  Future<void> start(_Upload u) async {
    final episode = u.episode;
    if (isShow && episode == null) return say(u, 'Choose which episode this file is first.');
    setState(() {
      u.running = true;
      u.tried = true;
      u.state = 'Checking…';
    });
    try {
      final problem = await _send(u, episode);
      u.done = problem == null;
      if (u.done) {
        if (!u.isSubtitle) episode?['hasFile'] = true;
        widget.onChanged();
      } else {
        u.state = problem!;
      }
    } catch (e) {
      u.state = errorText(e);
    }
    u.running = false;
    u.progress = null;
    if (mounted) setState(() {});
  }

  /// Null when the file is in the library, otherwise what went wrong.
  Future<String?> _send(_Upload u, Json? episode) async {
    final api = widget.api, name = u.file.name;
    await api.checkUpload(name, u.size);

    final Json sent;
    try {
      var shown = -1;
      // Closing the panel ends the stream, and with it the upload.
      final bytes = u.file.readAsByteStream().map((chunk) => mounted ? chunk : throw _Stopped());
      sent = await api.upload(name, u.size, bytes, onProgress: (p) {
        final percent = (p * 100).round();
        if (percent == shown || !mounted) return;
        shown = percent;
        setState(() {
          u.progress = p;
          u.state = 'Uploading · $percent%';
        });
      });
    } catch (e) {
      if (e is IOException || e is http.ClientException || e is _Stopped) {
        return 'The upload stopped. Check your connection and try again.';
      }
      rethrow;
    }

    say(u, sent['type'] == 'srt' ? 'Saving the subtitle…' : 'Uploaded. Filing it into your library…');
    try {
      final id = '${sent['id']}';
      final Json res;
      try {
        res = await api.importUpload(id, widget.kind, widget.item['id'] as int, episode: episode?['id'] as int?);
      } on TimeoutException {
        // It carries on without us; sending the file again would only file it twice.
        say(u, 'The server is still filing it. Look for it in your library in a few minutes.');
        return null;
      }
      if (res['done'] == true) {
        say(u, 'Done. The subtitle is saved.');
        return null;
      }
      var misses = 0;
      while (mounted) {
        await Future.delayed(const Duration(seconds: 4));
        final Json st;
        try {
          st = await api.uploadStatus(id, widget.kind, res['command'] as int);
          misses = 0;
        } catch (_) {
          if (++misses >= 5) rethrow; // one dropped reply doesn't mean the filing failed
          continue;
        }
        if (st['finished'] == true) {
          if (st['ok'] != true) {
            return "It couldn't be filed: ${st['message'] ?? st['state']}. Your upload was kept for a day.";
          }
          say(u, "Done. It's in your library.");
          return null;
        }
        say(u, st['state'] == 'queued' ? 'Waiting for its turn to be filed…' : 'Filing it into your library…');
      }
      return null;
    } catch (e) {
      return "It couldn't be filed: ${errorText(e)}";
    }
  }

  Future<void> chooseEpisode(_Upload u) async {
    final picked = await showDialog<Json>(
      context: context,
      builder: (context) => SimpleDialog(
        title: const Text('Which episode?'),
        children: [
          SizedBox(
            width: 480,
            height: MediaQuery.sizeOf(context).height * 0.6,
            child: ListView.builder(
              itemCount: episodes.length,
              itemBuilder: (context, i) {
                final e = episodes[i];
                return FocusRing(
                  child: ListTile(
                    dense: true,
                    autofocus: i == 0,
                    title: Text('${epCode(e)} ${e['title'] ?? ''}${e['hasFile'] == true ? ' (have)' : ''}'),
                    onTap: () => Navigator.pop(context, e),
                  ),
                );
              },
            ),
          ),
        ],
      ),
    );
    if (picked != null && mounted) setState(() => u.episode = picked);
  }

  @override
  Widget build(BuildContext context) {
    final muted = mutedStyle(context);
    final running = uploads.any((u) => u.running);
    final waiting = uploads.any((u) => !u.done);
    final bySeason = <int, List<Json>>{};
    for (final e in episodes) {
      bySeason.putIfAbsent(e['s'] as int, () => []).add(e);
    }
    final firstGap = bySeason.entries
        .where((s) => s.key > 0 && s.value.any((e) => e['aired'] == true && e['hasFile'] != true))
        .firstOrNull
        ?.key;
    final chosen = {
      for (final r in isShow ? seasonsOf(widget.item) : const <Json>[])
        if (r['on'] == true) r['n']
    };

    return PopScope(
      canPop: !waiting,
      onPopInvokedWithResult: (didPop, _) async {
        if (didPop) return;
        final leave = await askYesNo(
          context,
          title: running ? 'Stop uploading?' : 'Close without uploading?',
          text: running
              ? 'An upload is still running. Leaving stops it, and it starts from the beginning next time. '
                  'A file that is already being filed into your library carries on.'
              : "The files you chose haven't been uploaded.",
          yes: running ? 'Stop and leave' : 'Close',
          no: 'Stay',
        );
        if (leave && context.mounted) Navigator.pop(context);
      },
      child: ListView(
        shrinkWrap: true,
        padding: const EdgeInsets.fromLTRB(24, 0, 24, 24),
        children: [
          Align(
            alignment: Alignment.centerLeft,
            child: FilledButton.tonal(
              onPressed: picking || loading || (isShow && episodes.isEmpty) ? null : pick,
              child: Text(picking
                  ? 'Getting the files ready…'
                  : isShow
                      ? 'Choose several files'
                      : 'Choose files'),
            ),
          ),
          const SizedBox(height: 8),
          if (loading)
            const LinearProgressIndicator()
          else
            Text(
                !isShow
                    ? '.mkv, .mp4 or .srt. Subtitles are saved as English. '
                        'A video replaces the file you have for that movie.'
                    : episodes.isEmpty
                        ? "Couldn't load this show's episodes. Close this and try again."
                        : 'Pick an episode below and choose its file, or choose several files at once and they are '
                            'matched by name. .mkv, .mp4 or .srt. Subtitles are saved as English. '
                            'A video replaces the file you have for that episode.',
                style: muted),
          for (final u in uploads.where((u) => !u.fixed)) uploadRow(u),
          const SizedBox(height: 8),
          for (final MapEntry(key: s, value: list) in bySeason.entries)
            LibraryFold(
              key: ValueKey(s),
              open: s == firstGap,
              title: s == 0 ? 'Specials' : 'Season $s',
              detail: _seasonLine(s, list, chosen.contains(s)),
              children: () => [for (final e in list) episodeRow(e)],
            ),
        ],
      ),
    );
  }

  String _seasonLine(int s, List<Json> list, bool chosen) {
    final missing = list.where((e) => e['aired'] == true && e['hasFile'] != true).length;
    return [
      '${list.where((e) => e['hasFile'] == true).length} of ${list.length}',
      if (missing > 0) '$missing missing',
      if (s > 0 && !chosen) 'not downloading',
    ].join(' · ');
  }

  Widget episodeRow(Json e) {
    final have = e['hasFile'] == true;
    final own = uploads.where((u) => u.fixed && u.episode == e).toList();
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            spacing: 8,
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  spacing: 2,
                  children: [
                    Text('${epCode(e)} ${e['title'] ?? ''}', maxLines: 1, overflow: TextOverflow.ellipsis),
                    LibraryTag(have ? 'Have' : (e['aired'] == true ? 'Missing' : 'Not aired'), positive: have),
                  ],
                ),
              ),
              TextButton(
                onPressed: picking || own.any((u) => u.running) ? null : () => pick(e),
                child: Text('Choose file', semanticsLabel: 'Choose file for ${epCode(e)}'),
              ),
            ],
          ),
          for (final u in own) uploadRow(u),
        ],
      ),
    );
  }

  Widget uploadRow(_Upload u) {
    final e = u.episode;
    final locked = u.running || u.done;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: 6,
        children: [
          Text(u.file.name),
          Text(
              [
                fileSize(u.size),
                if (u.fixed && e != null) 'for ${epCode(e)}',
                if (e != null && e['hasFile'] == true && !u.isSubtitle && !u.done) 'replaces the file you have',
              ].join(' · '),
              style: mutedStyle(context)),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              if (isShow && !u.fixed)
                OutlinedButton(
                  onPressed: locked ? null : () => chooseEpisode(u),
                  child: Text(e == null ? 'Which episode?' : '${epCode(e)} ${e['title'] ?? ''}',
                      maxLines: 1, overflow: TextOverflow.ellipsis),
                ),
              if (!u.done)
                FilledButton(
                  onPressed: locked ? null : () => start(u),
                  child: Text(u.running
                      ? 'Uploading…'
                      : u.tried
                          ? 'Try again'
                          : 'Upload'),
                ),
              if (!locked) TextButton(onPressed: () => setState(() => uploads.remove(u)), child: const Text('Remove')),
            ],
          ),
          if (u.running) LinearProgressIndicator(value: u.progress),
          if (u.state.isNotEmpty) Text(u.state, style: mutedStyle(context)),
        ],
      ),
    );
  }
}
