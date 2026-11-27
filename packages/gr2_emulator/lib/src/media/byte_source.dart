import 'dart:io';
import 'dart:typed_data';

/// Random access to the bytes of one stored file, so that an extractor
/// reads the header of a multi-megabyte picture and nothing else, as the
/// firmware's loader does (`FUN_a02b22e8`: seek, then read).
abstract interface class ByteSource {
  /// Size of the file in bytes.
  int get length;

  /// Up to [count] bytes from [offset]; fewer (or none) when the file ends
  /// first.
  ///
  /// Throws a [ByteSourceException] when the storage cannot be read, which
  /// the extractors report as the loader's read failure.
  Uint8List read(int offset, int count);
}

/// A storage failure of a [ByteSource].
final class ByteSourceException implements Exception {
  /// Creates the failure with a text for logs.
  const new(this.message);

  /// What failed.
  final String message;

  @override
  String toString() => 'ByteSourceException: $message';
}

/// A [ByteSource] over bytes held in memory.
final class MemoryByteSource implements ByteSource {
  /// Wraps [bytes] without copying them.
  const new(this.bytes);

  /// The whole file.
  final Uint8List bytes;

  @override
  int get length => bytes.length;

  @override
  Uint8List read(int offset, int count) {
    if (offset < 0 || count < 0) {
      throw ByteSourceException('read($offset, $count) is out of range');
    }
    if (offset >= bytes.length) return Uint8List(0);
    final end = offset + count > bytes.length ? bytes.length : offset + count;
    return Uint8List.sublistView(bytes, offset, end);
  }
}

/// A [ByteSource] over a file on disk, read with synchronous seeks.
///
/// \[design\] Synchronous, because every extractor reads at most the
/// loader's bounded header window (and a movie's atom headers).
final class FileByteSource implements ByteSource {
  /// Opens [path] for reading.
  ///
  /// Throws a [ByteSourceException] when the file cannot be opened.
  factory open(String path) {
    try {
      return FileByteSource._(File(path).openSync());
    } on FileSystemException catch (e) {
      throw ByteSourceException('open $path: ${e.message}');
    }
  }

  new _(this._file);

  final RandomAccessFile _file;

  @override
  int get length {
    try {
      return _file.lengthSync();
    } on FileSystemException catch (e) {
      throw ByteSourceException('length: ${e.message}');
    }
  }

  @override
  Uint8List read(int offset, int count) {
    if (offset < 0 || count < 0) {
      throw ByteSourceException('read($offset, $count) is out of range');
    }
    try {
      _file.setPositionSync(offset);
      return _file.readSync(count);
    } on FileSystemException catch (e) {
      throw ByteSourceException('read($offset, $count): ${e.message}');
    }
  }

  /// Closes the file.
  ///
  /// Throws a [ByteSourceException] when the file cannot be closed.
  void close() {
    try {
      _file.closeSync();
    } on FileSystemException catch (e) {
      throw ByteSourceException('close: ${e.message}');
    }
  }
}
