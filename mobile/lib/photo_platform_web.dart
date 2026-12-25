import 'dart:js_interop';

import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:path/path.dart' as path;

@JS('sknPhotoStore.put')
external JSPromise<JSString> _put(
  JSString key,
  JSUint8Array bytes,
  JSBoolean cropToFrame,
);
@JS('sknPhotoStore.read')
external JSPromise<JSUint8Array> _read(JSString key);
@JS('sknPhotoStore.remove')
external JSPromise<JSAny?> _remove(JSString key);
@JS('location.reload')
external void reloadWebApp();

Future<String> saveQueuedPhoto(
  XFile source,
  String id, {
  required bool cropToFrame,
  required bool mirror,
}) async {
  final extension = path.extension(source.name).toLowerCase();
  final key = 'capture-$id${extension.isEmpty ? '.jpg' : extension}';
  return (await _put(
    key.toJS,
    (await source.readAsBytes()).toJS,
    cropToFrame.toJS,
  ).toDart).toDart;
}

Future<XFile> openQueuedPhoto(String key) async =>
    XFile.fromData((await _read(key.toJS).toDart).toDart, name: key);

Future<ImageProvider> queuedPhotoImage(String key) async =>
    MemoryImage((await _read(key.toJS).toDart).toDart);

Future<void> deleteQueuedPhoto(String key) async {
  await _remove(key.toJS).toDart;
}
