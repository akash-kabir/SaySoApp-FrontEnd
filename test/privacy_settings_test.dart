import 'package:flutter_test/flutter_test.dart';
import 'package:sayso_app/providers/chat_providers.dart';

void main() {
  test('Read receipts and app lock can change independently', () {
    const defaults = PrivacySettingsState();
    expect(defaults.readReceipts, isTrue);
    expect(defaults.appLockEnabled, isFalse);
    final private = defaults.copyWith(readReceipts: false);
    expect(private.copyWith(appLockEnabled: true).readReceipts, isFalse);
    expect(private.appLockEnabled, isFalse);
  });
}
