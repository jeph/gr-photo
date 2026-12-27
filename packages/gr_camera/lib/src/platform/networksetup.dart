import 'dart:async';
import 'dart:convert';
import 'dart:io';

/// How a command ended: its exit status and everything it printed.
typedef CommandResult = ({int exitCode, String output});

/// Runs macOS's `networksetup` with [arguments], writing [input] to its
/// standard input. It is killed when [abort] completes.
typedef NetworkSetup = Future<CommandResult> Function(
  List<String> arguments, {
  required Future<void> abort,
  String? input,
});

/// [NetworkSetup] on this Mac.
Future<CommandResult> runNetworkSetup(
  List<String> arguments, {
  required Future<void> abort,
  String? input,
}) async {
  final process = await Process.start('/usr/sbin/networksetup', arguments);
  unawaited(abort.then((_) => process.kill()));
  const decoder = Utf8Decoder(allowMalformed: true);
  final output = [
    process.stdout,
    process.stderr,
  ].map((stream) => stream.transform(decoder).join());
  if (input != null) process.stdin.writeln(input);
  try {
    await process.stdin.close();
  } on IOException {
    // It ended without reading its input; the output says why.
  }
  return (
    output: (await Future.wait(output)).join().trim(),
    exitCode: await process.exitCode,
  );
}

/// What `networksetup -setairportnetwork` said about a join. Its exit status
/// is 0 for most failures, so the text it prints decides
/// (research/macos-desktop.md §5).
enum JoinAnswer {
  /// It associated with the network: it prints nothing, or only that it
  /// could not add the network to the preferred ones.
  associated,

  /// No network of that name was in range.
  notFound,

  /// The network, or macOS, refused.
  refused,

  /// Wi-Fi is turned off, or its network service is.
  wifiOff,

  /// The interface is no Wi-Fi interface.
  noWifi;

  /// Reads the [result] of a join.
  factory read(CommandResult result) {
    final (:exitCode, :output) = result;
    return switch (output) {
      _
          when output.contains('Wi-Fi power is') ||
              output.contains('network services are disabled') =>
        wifiOff,
      _
          when output.contains('is not a Wi-Fi interface') ||
              output.contains('Wireless is not') =>
        noWifi,
      _ when output.contains('Could not find network') => notFound,
      _ when exitCode != 0 || output.contains('Failed to join') => refused,
      _ => associated,
    };
  }
}
