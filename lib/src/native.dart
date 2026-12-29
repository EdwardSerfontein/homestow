import 'dart:ffi';
import 'dart:io';

import 'package:ffi/ffi.dart';

final _findWindow = DynamicLibrary.open('user32.dll').lookupFunction<
    IntPtr Function(Pointer<Utf16>, Pointer<Utf16>),
    int Function(Pointer<Utf16>, Pointer<Utf16>)>('FindWindowW');

final _version = DynamicLibrary.open('version.dll');
final _infoSize = _version.lookupFunction<
    Uint32 Function(Pointer<Utf16>, Pointer<Uint32>),
    int Function(Pointer<Utf16>, Pointer<Uint32>)>('GetFileVersionInfoSizeW');
final _info = _version.lookupFunction<
    Int32 Function(Pointer<Utf16>, Uint32, Uint32, Pointer<Void>),
    int Function(Pointer<Utf16>, int, int, Pointer<Void>)>('GetFileVersionInfoW');
final _query = _version.lookupFunction<
    Int32 Function(Pointer<Void>, Pointer<Utf16>, Pointer<Pointer<Uint32>>, Pointer<Uint32>),
    int Function(Pointer<Void>, Pointer<Utf16>, Pointer<Pointer<Uint32>>,
        Pointer<Uint32>)>('VerQueryValueW');

/// Whether a Stow app has its window open.
bool isOpen(String app) => using((a) =>
    _findWindow('FLUTTER_RUNNER_WIN32_WINDOW'.toNativeUtf16(allocator: a),
        app.toNativeUtf16(allocator: a)) !=
    0);

/// A program's version, such as "1.3.1". Empty when it has none.
String versionOf(File exe) => using((a) {
      final path = exe.path.toNativeUtf16(allocator: a);
      final size = _infoSize(path, nullptr);
      if (size == 0) return '';
      final data = a<Uint8>(size).cast<Void>();
      final fixed = a<Pointer<Uint32>>(), length = a<Uint32>();
      if (_info(path, 0, size, data) == 0 ||
          _query(data, r'\'.toNativeUtf16(allocator: a), fixed, length) == 0) {
        return '';
      }
      final high = fixed.value[2], low = fixed.value[3];
      return '${high >> 16}.${high & 0xffff}.${low >> 16}';
    });
