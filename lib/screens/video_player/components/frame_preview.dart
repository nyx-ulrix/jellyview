import 'dart:typed_data';

import 'package:flutter/material.dart';

import 'package:fladder/util/frame_grabber.dart';

/// The picture at [position], read from the video itself, for videos the server made no preview images for.
class FramePreview extends StatefulWidget {
  const FramePreview({required this.url, required this.position, super.key});

  final String url;
  final Duration position;

  @override
  State<FramePreview> createState() => _FramePreviewState();
}

class _FramePreviewState extends State<FramePreview> {
  late final FrameGrabber _grabber = FrameGrabber(originalFileUrl(widget.url));
  Uint8List? _frame;

  void _request() => _grabber.request(widget.position, (frame) {
        if (mounted) setState(() => _frame = frame);
      });

  @override
  void initState() {
    super.initState();
    _request();
  }

  @override
  void didUpdateWidget(FramePreview oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.position != widget.position) _request();
  }

  @override
  void dispose() {
    _grabber.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => _frame == null
      ? const AspectRatio(aspectRatio: 16 / 9, child: ColoredBox(color: Colors.black54))
      : Image.memory(_frame!, gaplessPlayback: true, fit: BoxFit.contain);
}
