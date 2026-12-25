import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:path/path.dart' as path;
import 'package:path_provider/path_provider.dart';

import 'capture_crop.dart';

Future<String> saveQueuedPhoto(
  XFile source,
  String id, {
  required bool cropToFrame,
  required bool mirror,
}) async {
  final folder = await getApplicationDocumentsDirectory();
  final extension = cropToFrame ? '.jpg' : path.extension(source.path);
  final key = path.join(
    folder.path,
    'capture-$id${extension.isEmpty ? '.jpg' : extension}',
  );
  if (cropToFrame) {
    final cropped = await compute(cropCameraFrame, (
      bytes: await source.readAsBytes(),
      mirror: mirror,
    ));
    await File(key).writeAsBytes(cropped, flush: true);
  } else {
    await File(source.path).copy(key);
  }
  return key;
}

Future<XFile> openQueuedPhoto(String key) async => XFile(key);

Future<ImageProvider> queuedPhotoImage(String key) async =>
    FileImage(File(key));

Future<void> deleteQueuedPhoto(String key) async {
  await File(key).delete();
}

void reloadWebApp() {}
