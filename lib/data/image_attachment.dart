import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:image/image.dart' as image;
import 'package:path/path.dart' as p;

import 'ai/media_probe.dart';

const imageAttachmentMaxBytes = 5 * 1024 * 1024;
const imageAttachmentMaxSourceBytes = 64 * 1024 * 1024;
const imageAttachmentMaxEdge = 1568;

class SafeImageAttachment {
  const SafeImageAttachment(this.bytes, this.mime, {this.converted = false});
  final Uint8List bytes;
  final String mime;
  final bool converted;
}

// Require the container, dimensions and file type to agree before preserving
// bytes (including animation). Only decode the first frame for conversion.
String? _originalMime(String path, Uint8List bytes) {
  final size = imagePixelSize(bytes);
  if (size == null ||
      bytes.length > imageAttachmentMaxBytes ||
      size.width > imageAttachmentMaxEdge ||
      size.height > imageAttachmentMaxEdge) {
    return null;
  }
  final header = String.fromCharCodes(bytes.take(12));
  return switch (p.extension(path).toLowerCase()) {
    '.jpg' || '.jpeg' when header.startsWith('\xff\xd8\xff') => 'image/jpeg',
    '.png' when header.startsWith('\x89PNG\r\n\x1a\n') => 'image/png',
    '.gif' when header.startsWith('GIF87a') || header.startsWith('GIF89a') =>
      'image/gif',
    '.webp' when header.startsWith('RIFF') && header.endsWith('WEBP') =>
      'image/webp',
    _ => null,
  };
}

Future<SafeImageAttachment?> normalizeImageAttachment(String sourcePath) async {
  try {
    final file = File(sourcePath);
    final length = await file.length();
    if (length == 0 || length > imageAttachmentMaxSourceBytes) return null;
    final bytes = await file.readAsBytes();
    if (bytes.length != length) return null;
    final mime = _originalMime(sourcePath, bytes);
    if (mime != null) {
      final valid =
          await Isolate.run(() => image.decodeImage(bytes, frame: 0) != null);
      return valid ? SafeImageAttachment(bytes, mime) : null;
    }
    // Flutter delegates formats such as HEIC to the platform where available.
    final rgba = await _decodeScaled(bytes);
    return await Isolate.run(() => _jpeg(rgba));
  } catch (_) {
    return null;
  }
}

typedef _Pixels = ({int width, int height, ByteData data});

Future<_Pixels> _decodeScaled(Uint8List bytes) async {
  final buffer = await ui.ImmutableBuffer.fromUint8List(bytes);
  ui.ImageDescriptor? descriptor;
  ui.Codec? codec;
  ui.Image? frame;
  try {
    descriptor = await ui.ImageDescriptor.encoded(buffer);
    final width = descriptor.width;
    final height = descriptor.height;
    final edge = width > height ? width : height;
    if (width * height > 100000000) {
      throw const FormatException('Image too large');
    }
    final scale =
        edge > imageAttachmentMaxEdge ? imageAttachmentMaxEdge / edge : 1.0;
    codec = await descriptor.instantiateCodec(
      targetWidth: (width * scale).round().clamp(1, imageAttachmentMaxEdge),
      targetHeight: (height * scale).round().clamp(1, imageAttachmentMaxEdge),
    );
    frame = (await codec.getNextFrame()).image;
    final data =
        await frame.toByteData(format: ui.ImageByteFormat.rawStraightRgba);
    return (width: frame.width, height: frame.height, data: data!);
  } finally {
    frame?.dispose();
    codec?.dispose();
    descriptor?.dispose();
    buffer.dispose();
  }
}

SafeImageAttachment? _jpeg(_Pixels pixels) {
  final decoded = image.Image.fromBytes(
      width: pixels.width,
      height: pixels.height,
      bytes: pixels.data.buffer,
      bytesOffset: pixels.data.offsetInBytes,
      numChannels: 4);
  for (final quality in [90, 75, 55]) {
    final bytes = image.encodeJpg(decoded, quality: quality);
    if (bytes.length <= imageAttachmentMaxBytes) {
      return SafeImageAttachment(bytes, 'image/jpeg', converted: true);
    }
  }
  return null;
}
