import 'dart:io';

import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:path/path.dart' as path;
import 'package:path_provider/path_provider.dart';

Future<String> saveQueuedPhoto(XFile source, String id) async {
  final folder = await getApplicationDocumentsDirectory();
  final extension = path.extension(source.path);
  final key = path.join(
    folder.path,
    'capture-$id${extension.isEmpty ? '.jpg' : extension}',
  );
  await File(source.path).copy(key);
  return key;
}

Future<XFile> openQueuedPhoto(String key) async => XFile(key);

Future<ImageProvider> queuedPhotoImage(String key) async =>
    FileImage(File(key));

Future<void> deleteQueuedPhoto(String key) async {
  await File(key).delete();
}

void reloadWebApp() {}
