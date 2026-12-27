import 'package:flutter_test/flutter_test.dart';
import 'package:gr_camera/src/platform/networksetup.dart';

/// Every text is what `networksetup` in macOS 27 prints
/// (research/macos-desktop.md §5).
void main() {
  for (final (output, answer) in [
    ('', JoinAnswer.associated),
    (
      'Failed to add GR_1234567 to preferred networks list',
      JoinAnswer.associated,
    ),
    ('Could not find network GR_1234567.', JoinAnswer.notFound),
    (
      'Failed to join network GR_1234567.\n'
          'Error: -3900  The operation couldn’t be completed. '
          '(com.apple.wifi.apple80211API.error error -3900.)',
      JoinAnswer.refused,
    ),
    ('You cannot join a network when Wi-Fi power is off.', JoinAnswer.wifiOff),
    ('All Wi-Fi network services are disabled.', JoinAnswer.wifiOff),
    ('en0 is not a Wi-Fi interface.', JoinAnswer.noWifi),
    ('Wireless is not available.', JoinAnswer.noWifi),
  ]) {
    test('"$output" with exit status 0 is ${answer.name}', () {
      expect(JoinAnswer.read((exitCode: 0, output: output)), answer);
    });
  }

  test('an exit status other than 0 is a refusal, whatever it says', () {
    expect(
      JoinAnswer.read((
        exitCode: 14,
        output: '** Error: Command requires admin privileges.',
      )),
      JoinAnswer.refused,
    );
  });
}
